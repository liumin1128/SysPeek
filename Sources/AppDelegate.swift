import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let panel = PanelViewController()
    private let sampler = SystemSampler()
    private let sampleQueue = DispatchQueue(label: "com.deepseek.syspeek.sampler", qos: .utility)

    private var timer: Timer?
    private var latest: Snapshot?
    private var cpuHistory: [Double] = []
    private var memoryHistory: [Double] = []
    private var isSampling = false
    private var panelVisible = false
    private var presentingContextMenu = false
    private var lastPopoverClose = Date.distantPast

    private var interval = Preferences.interval
    private var components = Preferences.statusComponents
    private var settingsController: SettingsWindowController?

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        interval = Preferences.interval
        components = Preferences.statusComponents
        // 把旧版布尔开关迁移成新的顺序数组并落盘
        Preferences.setStatusComponents(components)

        setupMainMenu()

        // 移动过 App 后，让登录项指向当前可执行文件
        if LaunchAgent.isEnabled {
            LaunchAgent.setEnabled(true)
        }

        setupStatusItem()
        setupPopover()
        panel.setRefreshLabel(interval)

        updateTimerState()
        refreshNow()

        let firstLaunch = !UserDefaults.standard.bool(forKey: "hasLaunchedBefore")
        if firstLaunch {
            UserDefaults.standard.set(true, forKey: "hasLaunchedBefore")
        }
        if firstLaunch || CommandLine.arguments.contains("--show-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.showPopover()
            }
        }
        if CommandLine.arguments.contains("--show-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.openSettings()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
    }

    // MARK: - 菜单

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        let about = NSMenuItem(title: "关于 SysPeek", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)

        let settings = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 SysPeek", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)

        NSApp.mainMenu = mainMenu
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let open = NSMenuItem(title: "打开监控面板", action: #selector(openPanelFromMenu), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let settings = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let login = NSMenuItem(
            title: "登录时自动启动",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        login.target = self
        login.state = LaunchAgent.isEnabled ? .on : .off
        login.toolTip = "写入 ~/Library/LaunchAgents/\(LaunchAgent.label).plist，下次登录生效"
        menu.addItem(login)

        menu.addItem(.separator())

        let about = NSMenuItem(title: "关于 SysPeek", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let quit = NSMenuItem(title: "退出 SysPeek", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    // MARK: - 状态栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: StatusBarRenderer.width(for: components))
        guard let button = statusItem.button else { return }

        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.title = ""
        button.toolTip = "SysPeek · 左键查看详情 · 右键更多设置\nMEM 文本显示内存使用率"
        button.setAccessibilityLabel("SysPeek 系统监控")
        button.setAccessibilityHelp("左键打开监控面板，右键打开菜单")

        updateStatusItem(with: nil)
    }

    private func updateStatusItem(with snapshot: Snapshot?) {
        guard let button = statusItem.button else { return }
        let image = StatusBarRenderer.image(
            components: components,
            snapshot: snapshot,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory
        )
        statusItem.length = image.size.width
        button.image = image
        button.title = ""
        button.imagePosition = .imageOnly

    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if presentingContextMenu { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    // MARK: - 采样

    private func currentSampleOptions() -> SampleOptions {
        let panelOpen = panelVisible
        return SampleOptions(
            cpu: components.needsCPU || panelOpen,
            memory: components.needsMemory || panelOpen,
            disk: panelOpen,
            network: components.needsNetwork || panelOpen,
            processes: panelOpen,
            load: panelOpen
        )
    }

    private var shouldRunTimer: Bool {
        components.anyEnabled || panelVisible
    }

    private func updateTimerState() {
        guard shouldRunTimer else {
            timer?.invalidate()
            timer = nil
            return
        }
        if timer == nil {
            startTimer()
        }
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        timer.tolerance = min(0.15, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func restartTimer() {
        timer?.invalidate()
        timer = nil
        updateTimerState()
    }

    private func refreshNow() {
        guard !isSampling else { return }
        let options = currentSampleOptions()
        guard !options.isEmpty else { return }

        isSampling = true
        sampleQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.sampler.sample(options: options)
            DispatchQueue.main.async {
                self.isSampling = false
                self.apply(snapshot, options: options)
            }
        }
    }

    private func apply(_ snapshot: Snapshot, options: SampleOptions) {
        latest = snapshot

        if options.cpu {
            cpuHistory.append(snapshot.cpu)
            if cpuHistory.count > 120 {
                cpuHistory.removeFirst(cpuHistory.count - 120)
            }
        }
        if options.memory {
            memoryHistory.append(snapshot.memory.usage)
            if memoryHistory.count > 120 {
                memoryHistory.removeFirst(memoryHistory.count - 120)
            }
        }

        updateStatusItem(with: snapshot)

        if popover.isShown {
            panel.update(with: snapshot, history: cpuHistory)
            let size = panel.preferredSize
            if abs(size.height - popover.contentSize.height) > 0.5 {
                popover.contentSize = size
            }
        }

        settingsController?.updateData(
            snapshot: snapshot,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory
        )
    }

    // MARK: - 弹窗

    private func setupPopover() {
        popover = NSPopover()
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        panel.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        panel.onQuit = {
            NSApp.terminate(nil)
        }
        panel.onPreferredSizeChange = { [weak self] size in
            guard let self, self.popover.isShown else { return }
            self.popover.contentSize = size
        }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        if Date().timeIntervalSince(lastPopoverClose) < 0.2 { return }
        showPopover()
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        guard !popover.isShown else { return }

        preparePanelForDisplay()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func preparePanelForDisplay() {
        panel.update(with: latest ?? Snapshot(), history: cpuHistory)
        panel.view.layoutSubtreeIfNeeded()
        popover.contentSize = panel.preferredSize
    }

    func popoverWillShow(_ notification: Notification) {
        panelVisible = true
        updateTimerState()
        refreshNow()
    }

    func popoverDidClose(_ notification: Notification) {
        panelVisible = false
        lastPopoverClose = Date()
        updateTimerState()
    }

    // MARK: - 设置

    private func makeSettingsController() -> SettingsWindowController {
        let controller = SettingsWindowController(components: components, interval: interval)
        controller.onComponentsChanged = { [weak self] components in
            self?.applyComponents(components)
        }
        controller.onIntervalChanged = { [weak self] interval in
            self?.applyInterval(interval)
        }
        return controller
    }

    @objc private func openSettings() {
        if settingsController == nil {
            settingsController = makeSettingsController()
        }
        guard let controller = settingsController else { return }
        if popover.isShown {
            popover.performClose(nil)
        }
        controller.updateData(
            snapshot: latest,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory
        )
        controller.present()
    }

    private func applyComponents(_ newComponents: StatusComponents) {
        components = newComponents
        Preferences.setStatusComponents(newComponents)

        if !newComponents.needsCPU && !panelVisible {
            cpuHistory.removeAll()
        }
        if !newComponents.needsMemory && !panelVisible {
            memoryHistory.removeAll()
        }

        updateStatusItem(with: latest)
        updateTimerState()

        if newComponents.anyEnabled || panelVisible {
            refreshNow()
        }
    }

    private func applyInterval(_ newInterval: Double) {
        interval = newInterval
        Preferences.setInterval(newInterval)
        panel.setRefreshLabel(newInterval)
        restartTimer()
        refreshNow()
    }

    // MARK: - 右键菜单

    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = buildMenu()
        presentingContextMenu = true
        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
        presentingContextMenu = false
    }

    @objc private func openPanelFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.showPopover()
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let enabled = !LaunchAgent.isEnabled
        if !LaunchAgent.setEnabled(enabled) {
            presentAlert(title: "无法修改登录项", message: "请检查 ~/Library/LaunchAgents 目录是否可写。")
        }
    }

    @objc private func showAbout() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        presentAlert(
            title: "SysPeek \(version)",
            message: """
            常驻菜单栏的 macOS 系统实时监控。

            · CPU 占用、每核占用、负载
            · 内存构成、内存压力与交换
            · 磁盘容量、实时网络吞吐
            · 状态栏组件可自由组合，未启用的组件不会采样
            · 纯原生 Swift + AppKit，无第三方依赖

            左键点击图标查看面板，右键打开菜单。
            """
        )
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func presentAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
