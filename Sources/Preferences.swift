import Foundation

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
    }

    static func register() {
        UserDefaults.standard.register(defaults: [Key.interval: 1.0])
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
}

enum LaunchAgent {
    static let label = "com.deepseek.syspeek"

    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        if enabled {
            guard let executable = Bundle.main.executablePath, !executable.isEmpty else { return false }
            let propertyList: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executable],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive",
                "LimitLoadToSessionType": "Aqua",
            ]
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                let data = try PropertyListSerialization.data(
                    fromPropertyList: propertyList,
                    format: .xml,
                    options: 0
                )
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                return false
            }
        } else {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                return true
            } catch {
                return false
            }
        }
    }
}
