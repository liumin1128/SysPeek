import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private let panel = PanelViewController()
    private let sampler = SystemSampler()
    private let sampleQueue = DispatchQueue(label: "com.deepseek.syspeek.sampler", qos: .utility)

    private var timer: Timer?
    private var latest: Snapshot?
    private var history: [Double] = []
    private var isSampling = false
    private var hasSampledOnce = false
    private var panelVisible = false
    private var presentingContextMenu = false
    private var lastPopoverClose = Date.distantPast

    private var currentInterval = Preferences.interval
    private var currentMode = Preferences.mode
    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        currentInterval = Preferences.interval
        currentMode = Preferences.mode

        setupMainMenu()

        // 移动过 App 后，让登录项指向当前可执行文件
        if LaunchAgent.isEnabled {
            LaunchAgent.setEnabled(true)
        }

        setupStatusItem()
        setupPopover()
        restartTimer()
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
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
    }

    // MARK: - 状态栏

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        let about = NSMenuItem(title: "关于 SysPeek", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        appMenu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 SysPeek", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }

        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.title = " SysPeek"
        button.toolTip = "SysPeek · CPU / 内存 / 磁盘实时监控\n左键查看详情 · 右键更多设置"
    }

    private func updateStatusItem(with snapshot: Snapshot?) {
        guard let button = statusItem.button else { return }

        let cpu = snapshot?.cpu ?? 0
        let memory = snapshot?.memory.usage ?? 0
        let cpuText = snapshot == nil ? "  —" : Fmt.menuPercent(cpu)
        let memoryText = snapshot == nil ? "  —" : Fmt.menuPercent(memory)

        switch currentMode {
        case .graph:
            button.image = StatusGraph.image(values: history)
            button.imagePosition = .imageLeading
            button.title = "\(cpuText) · \(memoryText)"
        case .text:
            button.image = nil
            button.title = "CPU \(cpuText)  RAM \(memoryText)"
        case .icon:
            button.image = StatusGraph.image(values: history)
            button.imagePosition = .imageOnly
            button.title = ""
        }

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

    private func restartTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: currentInterval, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        timer.tolerance = min(0.15, currentInterval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refreshNow() {
        guard !isSampling else { return }
        isSampling = true
        let includeProcesses = panelVisible || !hasSampledOnce
        sampleQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.sampler.sample(includeProcesses: includeProcesses)
            DispatchQueue.main.async {
                self.isSampling = false
                self.hasSampledOnce = true
                self.apply(snapshot)
            }
        }
    }

    private func apply(_ snapshot: Snapshot) {
        latest = snapshot
        history.append(snapshot.cpu)
        if history.count > 120 {
            history.removeFirst(history.count - 120)
        }

        updateStatusItem(with: snapshot)

        if popover.isShown {
            panel.update(with: snapshot, history: history)
            let size = panel.preferredSize
            if abs(size.height - popover.contentSize.height) > 0.5 {
                popover.contentSize = size
            }
        }
    }

    // MARK: - 弹窗

    private func setupPopover() {
        popover = NSPopover()
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        panel.onIntervalChange = { [weak self] value in
            guard let self else { return }
            self.currentInterval = value
            Preferences.setInterval(value)
            self.panel.selectInterval(value)
            self.restartTimer()
            self.refreshNow()
        }

        panel.onDisplayModeChange = { [weak self] mode in
            guard let self else { return }
            self.currentMode = mode
            Preferences.setMode(mode)
            self.panel.selectDisplayMode(mode)
            self.updateStatusItem(with: self.latest)
        }

        panel.onQuit = {
            NSApp.terminate(nil)
        }

        panel.selectInterval(currentInterval)
        panel.selectDisplayMode(currentMode)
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
        if let latest {
            panel.update(with: latest, history: history)
        } else {
            panel.update(with: Snapshot(), history: [])
        }
        panel.view.layoutSubtreeIfNeeded()
        popover.contentSize = panel.preferredSize
    }

    func popoverWillShow(_ notification: Notification) {
        panelVisible = true
        refreshNow()
    }

    func popoverDidClose(_ notification: Notification) {
        panelVisible = false
        lastPopoverClose = Date()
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

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let open = NSMenuItem(title: "打开监控面板", action: #selector(openPanelFromMenu), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())

        let displayItem = NSMenuItem(title: "菜单栏显示", action: nil, keyEquivalent: "")
        let displayMenu = NSMenu()
        for mode in DisplayMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(changeDisplayMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == currentMode ? .on : .off
            displayMenu.addItem(item)
        }
        displayItem.submenu = displayMenu
        menu.addItem(displayItem)

        let intervalItem = NSMenuItem(title: "刷新频率", action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu()
        for seconds in [1.0, 2.0, 5.0] {
            let item = NSMenuItem(
                title: "\(Int(seconds)) 秒",
                action: #selector(changeInterval(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = seconds
            item.state = abs(seconds - currentInterval) < 0.01 ? .on : .off
            intervalMenu.addItem(item)
        }
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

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

    @objc private func openPanelFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.showPopover()
        }
    }

    @objc private func changeDisplayMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = DisplayMode(rawValue: raw) else { return }
        currentMode = mode
        Preferences.setMode(mode)
        panel.selectDisplayMode(mode)
        updateStatusItem(with: latest)
    }

    @objc private func changeInterval(_ sender: NSMenuItem) {
        guard let value = (sender.representedObject as? NSNumber)?.doubleValue else { return }
        currentInterval = value
        Preferences.setInterval(value)
        panel.selectInterval(value)
        restartTimer()
        refreshNow()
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

            · CPU 总占用、每核占用、负载
            · 内存构成（应用 / 联动 / 压缩 / 缓存）与交换
            · 磁盘容量、实时网络吞吐
            · 纯原生 Swift + AppKit，无第三方依赖

            左键点击图标查看面板，右键打开设置菜单。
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

// MARK: - 菜单栏迷你曲线

private enum StatusGraph {
    static func image(values: [Double]) -> NSImage {
        let size = NSSize(width: 38, height: 17)
        let image = NSImage(size: size, flipped: false) { rect in
            let samples = Array(values.suffix(36))
            let ink = NSColor(srgbRed: 0.36, green: 0.62, blue: 1.0, alpha: 1)

            guard samples.count >= 2 else {
                let placeholder = NSBezierPath()
                placeholder.move(to: NSPoint(x: 1, y: 4))
                placeholder.line(to: NSPoint(x: rect.maxX - 1, y: 4))
                placeholder.lineWidth = 1.4
                placeholder.lineCapStyle = .round
                ink.withAlphaComponent(0.55).setStroke()
                placeholder.stroke()
                return true
            }

            let plot = NSRect(x: 1, y: 2.5, width: rect.width - 2, height: rect.height - 5)
            let step = plot.width / CGFloat(samples.count - 1)
            var points: [NSPoint] = []
            points.reserveCapacity(samples.count)
            for (index, value) in samples.enumerated() {
                let x = plot.minX + CGFloat(index) * step
                let y = plot.minY + plot.height * CGFloat(Fmt.clampPercent(value))
                points.append(NSPoint(x: x, y: y))
            }

            let area = NSBezierPath()
            area.move(to: NSPoint(x: plot.minX, y: plot.minY))
            for point in points { area.line(to: point) }
            area.line(to: NSPoint(x: points[points.count - 1].x, y: plot.minY))
            area.close()
            ink.withAlphaComponent(0.26).setFill()
            area.fill()

            let line = NSBezierPath()
            line.move(to: points[0])
            for point in points.dropFirst() { line.line(to: point) }
            line.lineWidth = 1.3
            line.lineJoinStyle = .round
            line.lineCapStyle = .round
            ink.withAlphaComponent(0.95).setStroke()
            line.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}
