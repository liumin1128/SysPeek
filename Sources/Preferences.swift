import Darwin
import Foundation
import ServiceManagement

enum Preferences {
    private enum Key {
        static let interval = "refreshInterval"
        static let order = "status.order"

        // 1.1 及以前的布尔开关，仅用于迁移
        static let legacyCPU = "status.cpuText"
        static let legacyCPUSparkline = "status.cpuSparkline"
        static let legacyCPUCores = "status.cpuCores"
        static let legacyMemory = "status.memoryText"
        static let legacyMemorySparkline = "status.memorySparkline"
        static let legacyNetwork = "status.network"

#if !APP_STORE
        static let rankingsEnabled = "panel.rankings.enabled"
        static let rankingsLimit = "panel.rankings.limit"
#endif
    }

    static func register() {
        var defaults: [String: Any] = [Key.interval: 1.0]
#if !APP_STORE
        defaults[Key.rankingsEnabled] = true
        defaults[Key.rankingsLimit] = RankingOptions.defaultLimit
#endif
        UserDefaults.standard.register(defaults: defaults)
    }

    // MARK: 刷新间隔

    static var interval: Double {
        let value = UserDefaults.standard.double(forKey: Key.interval)
        return [1.0, 2.0, 5.0].contains(value) ? value : 1.0
    }

    static func setInterval(_ value: Double) {
        UserDefaults.standard.set(value, forKey: Key.interval)
    }

    // MARK: 状态栏组件

    static var statusComponents: StatusComponents {
        let defaults = UserDefaults.standard

        if let raw = defaults.array(forKey: Key.order) as? [String] {
            let kinds = raw.compactMap(StatusComponentKind.init(rawValue:))
            return StatusComponents(order: kinds)
        }

        // 从 1.1 的六组布尔开关迁移，保留用户当时的选择
        let legacy: [(StatusComponentKind, String)] = [
            (.cpuText, Key.legacyCPU),
            (.cpuSparkline, Key.legacyCPUSparkline),
            (.cpuCores, Key.legacyCPUCores),
            (.memoryText, Key.legacyMemory),
            (.memorySparkline, Key.legacyMemorySparkline),
            (.network, Key.legacyNetwork),
        ]
        var migrated: [StatusComponentKind] = []
        var foundLegacy = false
        for (kind, key) in legacy {
            if let value = defaults.object(forKey: key) as? Bool {
                foundLegacy = true
                if value { migrated.append(kind) }
            }
        }
        if foundLegacy {
            return StatusComponents(order: migrated)
        }
        return .standard
    }

    static func setStatusComponents(_ components: StatusComponents) {
        let defaults = UserDefaults.standard
        defaults.set(components.order.map(\.rawValue), forKey: Key.order)
        for key in [
            Key.legacyCPU, Key.legacyCPUSparkline, Key.legacyCPUCores,
            Key.legacyMemory, Key.legacyMemorySparkline, Key.legacyNetwork,
        ] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: 主面板排行

#if !APP_STORE
    static var rankings: RankingOptions {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: Key.rankingsEnabled) as? Bool ?? true
        let limit = defaults.integer(forKey: Key.rankingsLimit)
        return RankingOptions(
            enabled: enabled,
            limit: limit == 0 ? RankingOptions.defaultLimit : limit
        )
    }

    static func setRankings(_ options: RankingOptions) {
        let defaults = UserDefaults.standard
        defaults.set(options.enabled, forKey: Key.rankingsEnabled)
        defaults.set(options.limit, forKey: Key.rankingsLimit)
    }
#endif
}

// MARK: - 登录自启

/// macOS 13+ 统一使用 `SMAppService.mainApp`，不再写 LaunchAgent。
/// 首次启动会清理旧版本留下的 `~/Library/LaunchAgents/com.deepseek.syspeek.plist`；
/// App Sandbox 下这次清理会被拒绝，直接忽略即可。
enum LoginItem {
    static let legacyLabel = "com.deepseek.syspeek"

    private static var migrationKey: String { "loginItem.migratedLegacyAgent" }

    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static var isEnabled: Bool {
        let value = SMAppService.mainApp.status
        return value == .enabled || value == .requiresApproval
    }

    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("SysPeek: 登录项更新失败: \(error.localizedDescription)")
            return false
        }
    }

    /// 只在首次启动尝试一次。旧 LaunchAgent 存在时，说明用户曾开启登录自启，
    /// 迁移为 SMAppService，避免升级后静默丢失设置。
    static func migrateLegacyLaunchAgentIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migrationKey) else { return }
        defaults.set(true, forKey: migrationKey)

        let url = legacyLaunchAgentURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        let wasRegistered = isEnabled
        do {
            try FileManager.default.removeItem(at: url)
            NSLog("SysPeek: 已清理旧版 LaunchAgent")
        } catch {
            // 沙盒内无法访问真实用户目录，属于预期失败。
            NSLog("SysPeek: 清理旧版 LaunchAgent 失败（已忽略）: \(error.localizedDescription)")
        }

        if wasRegistered || SMAppService.mainApp.status == .notRegistered {
            try? SMAppService.mainApp.register()
        }
    }

    /// 沙盒内 `homeDirectoryForCurrentUser` 指向容器，因此用 passwd 取真实用户目录。
    private static var legacyLaunchAgentURL: URL {
        let home: URL
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            home = URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        } else {
            home = FileManager.default.homeDirectoryForCurrentUser
        }
        return home
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(legacyLabel).plist")
    }
}
