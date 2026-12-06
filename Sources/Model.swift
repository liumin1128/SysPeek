import Foundation

// MARK: - 状态栏组件

enum StatusComponentKind: String, CaseIterable, Hashable {
    case cpuText
    case cpuSparkline
    case cpuCores
    case memoryText
    case memorySparkline
    case network

    var title: String {
        switch self {
        case .cpuText: return "CPU 百分比"
        case .cpuSparkline: return "CPU 折线"
        case .cpuCores: return "CPU 核心柱"
        case .memoryText: return "内存占用"
        case .memorySparkline: return "内存折线"
        case .network: return "网络速率"
        }
    }

    var isCPU: Bool {
        self == .cpuText || self == .cpuSparkline || self == .cpuCores
    }

    var isMemory: Bool {
        self == .memoryText || self == .memorySparkline
    }
}

struct StatusComponents: Equatable {
    /// 显示区中的组件，数组顺序就是状态栏从左到右的顺序。
    var order: [StatusComponentKind]

    init(order: [StatusComponentKind] = StatusComponentKind.allCases) {
        var seen = Set<StatusComponentKind>()
        self.order = order.filter { seen.insert($0).inserted }
    }

    static let standard = StatusComponents()

    var anyEnabled: Bool { !order.isEmpty }
    var needsCPU: Bool { order.contains { $0.isCPU } }
    var needsMemory: Bool { order.contains { $0.isMemory } }
    var needsNetwork: Bool { order.contains(.network) }
}

// MARK: - 采样范围

/// 主面板进程排行配置。开关决定是否扫描，limit 决定池化行数与采样 Top-N。
struct RankingOptions: Equatable {
    static let allowedLimits = [3, 5, 8, 10]
    static let defaultLimit = 5

    var enabled: Bool
    var limit: Int

    init(enabled: Bool, limit: Int = RankingOptions.defaultLimit) {
        self.enabled = enabled
        self.limit = RankingOptions.allowedLimits.contains(limit)
            ? limit
            : RankingOptions.defaultLimit
    }

    static let disabled = RankingOptions(enabled: false)
    static let standard = RankingOptions(enabled: true)
}

/// 每一轮实际需要访问哪些系统 API。
/// 面板关闭时按状态栏组件裁剪；面板打开时全量采样供详细面板使用。
struct SampleOptions {
    var cpu = false
    var memory = false
    var disk = false
    var network = false
    var rankings = RankingOptions.disabled
    var load = false

    var isEmpty: Bool {
        !cpu && !memory && !disk && !network && !load && !rankings.enabled
    }
}

// MARK: - 数据模型

struct ProcessStat: Equatable {
    let pid: pid_t
    let name: String
    /// 单核口径的 CPU 占用，多线程进程可能超过 100%
    let cpu: Double
    /// 物理内存足迹（phys_footprint），单位 byte
    let memory: UInt64
}

struct MemoryStats {
    var total: UInt64 = 0
    /// App 内存（anonymous / internal，扣除可回收部分）
    var app: UInt64 = 0
    /// 联动内存（wired，不可换出）
    var wired: UInt64 = 0
    /// 压缩内存
    var compressed: UInt64 = 0
    /// 文件缓存（可回收）
    var cached: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0

    var used: UInt64 { app &+ wired &+ compressed }
    var usage: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(used) / Double(total)))
    }
    var free: UInt64 {
        total > used + cached ? total - used - cached : 0
    }

    /// 内存压力：不可轻易回收的内存 + 已换出内存占总内存的比例。
    /// 与 Activity Monitor 的“已用内存”不同，缓存和应用匿名页不计入压力。
    var pressure: Double {
        guard total > 0 else { return 0 }
        let bytes = Double(wired) + Double(compressed) + Double(swapUsed)
        return min(1, max(0, bytes / Double(total)))
    }
}

struct DiskStats {
    var total: UInt64 = 0
    var free: UInt64 = 0

    var used: UInt64 { total > free ? total - free : 0 }
    var usage: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(used) / Double(total)))
    }
}

struct NetworkStats {
    /// 每秒下行字节
    var down: Double = 0
    /// 每秒上行字节
    var up: Double = 0
}

struct Snapshot {
    var date = Date()
    /// 整机 CPU 占用 0...1
    var cpu: Double = 0
    /// 用户态 / 系统态占比 0...1
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    var perCore: [Double] = []
    var coreCount: Int = 0
    var load: [Double] = [0, 0, 0]
    var memory = MemoryStats()
    var disk = DiskStats()
    var network = NetworkStats()
    var uptime: TimeInterval = 0
    var processCount: Int = 0
    var topCPU: [ProcessStat] = []
    var topMemory: [ProcessStat] = []
}

// MARK: - 显示格式化

enum Fmt {
    static func percent(_ fraction: Double) -> String {
        "\(Int((max(0, fraction) * 100).rounded()))%"
    }

    static func bytes(_ value: UInt64) -> String {
        let v = Double(value)
        if v >= 1_099_511_627_776 {          // >= 1 TB
            return String(format: "%.1f TB", v / 1_099_511_627_776)
        }
        if v >= 1_073_741_824 {              // >= 1 GB
            let gb = v / 1_073_741_824
            return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
        }
        if v >= 1_048_576 {
            return String(format: "%.0f MB", v / 1_048_576)
        }
        if v >= 1024 {
            return String(format: "%.0f KB", v / 1024)
        }
        return String(format: "%.0f B", v)
    }

    /// 磁盘容量遵循 macOS 的十进制习惯（1 GB = 1,000,000,000 B）
    static func diskBytes(_ value: UInt64) -> String {
        let v = Double(value)
        if v >= 1_000_000_000_000 {
            return String(format: "%.1f TB", v / 1_000_000_000_000)
        }
        if v >= 1_000_000_000 {
            let gb = v / 1_000_000_000
            return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
        }
        if v >= 1_000_000 {
            return String(format: "%.0f MB", v / 1_000_000)
        }
        return String(format: "%.0f KB", v / 1_000)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let v = max(0, bytesPerSecond)
        if v >= 1_000_000_000 {
            return String(format: "%.1f GB/s", v / 1_000_000_000)
        }
        if v >= 1_000_000 {
            return String(format: "%.1f MB/s", v / 1_000_000)
        }
        if v >= 1_000 {
            return String(format: "%.0f KB/s", v / 1_000)
        }
        return String(format: "%.0f B/s", v)
    }

    /// 状态栏网络小字专用，尽量短
    static func compactRate(_ bytesPerSecond: Double) -> String {
        let v = max(0, bytesPerSecond)
        if v >= 1_000_000_000 {
            return String(format: "%.1fG/s", v / 1_000_000_000)
        }
        if v >= 100_000_000 {
            return String(format: "%.0fM/s", v / 1_000_000)
        }
        if v >= 1_000_000 {
            return String(format: "%.1fM/s", v / 1_000_000)
        }
        if v >= 1_000 {
            return String(format: "%.0fK/s", v / 1_000)
        }
        return String(format: "%.0fB/s", v)
    }

    static func load(_ values: [Double]) -> String {
        let v = values.count >= 3 ? values : values + Array(repeating: 0, count: max(0, 3 - values.count))
        return String(format: "%.2f / %.2f / %.2f", v[0], v[1], v[2])
    }

    static func uptime(_ interval: TimeInterval) -> String {
        let total = Int(max(0, interval))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 {
            return hours > 0 ? "\(days) 天 \(hours) 小时" : "\(days) 天"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分" : "\(hours) 小时"
        }
        return max(1, minutes) == 1 ? "1 分钟" : "\(max(1, minutes)) 分钟"
    }

    static func clampPercent(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}
