import Foundation

enum Preferences {
    private static let intervalKey = "refreshInterval"
    private static let modeKey = "displayMode"

    static func register() {
        UserDefaults.standard.register(defaults: [
            intervalKey: 1.0,
            modeKey: DisplayMode.graph.rawValue,
        ])
    }

    static var interval: Double {
        let value = UserDefaults.standard.double(forKey: intervalKey)
        return [1.0, 2.0, 5.0].contains(value) ? value : 1.0
    }

    static func setInterval(_ value: Double) {
        UserDefaults.standard.set(value, forKey: intervalKey)
    }

    static var mode: DisplayMode {
        let raw = UserDefaults.standard.string(forKey: modeKey) ?? ""
        return DisplayMode(rawValue: raw) ?? .graph
    }

    static func setMode(_ mode: DisplayMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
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
