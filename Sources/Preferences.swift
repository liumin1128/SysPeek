import Foundation

enum Preferences {
    private enum Key {
        static let interval = "refreshInterval"
        static let cpuText = "status.cpuText"
        static let cpuSparkline = "status.cpuSparkline"
        static let cpuCores = "status.cpuCores"
        static let memoryText = "status.memoryText"
        static let memorySparkline = "status.memorySparkline"
        static let network = "status.network"
    }

    static func register() {
        UserDefaults.standard.register(defaults: [
            Key.interval: 1.0,
            Key.cpuText: true,
            Key.cpuSparkline: true,
            Key.cpuCores: true,
            Key.memoryText: true,
            Key.memorySparkline: true,
            Key.network: true,
        ])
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
        func flag(_ key: String, fallback: Bool) -> Bool {
            (defaults.object(forKey: key) as? Bool) ?? fallback
        }
        return StatusComponents(
            cpuText: flag(Key.cpuText, fallback: true),
            cpuSparkline: flag(Key.cpuSparkline, fallback: true),
            cpuCores: flag(Key.cpuCores, fallback: true),
            memoryText: flag(Key.memoryText, fallback: true),
            memorySparkline: flag(Key.memorySparkline, fallback: true),
            network: flag(Key.network, fallback: true)
        )
    }

    static func setStatusComponents(_ components: StatusComponents) {
        let defaults = UserDefaults.standard
        defaults.set(components.cpuText, forKey: Key.cpuText)
        defaults.set(components.cpuSparkline, forKey: Key.cpuSparkline)
        defaults.set(components.cpuCores, forKey: Key.cpuCores)
        defaults.set(components.memoryText, forKey: Key.memoryText)
        defaults.set(components.memorySparkline, forKey: Key.memorySparkline)
        defaults.set(components.network, forKey: Key.network)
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
