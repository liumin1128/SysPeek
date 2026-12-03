import Darwin
import Foundation

/// 直接读取 Mach / BSD 层计数器，避免 fork 子进程，采样开销极低。
/// 非线程安全：请固定在一个串行队列上调用。
final class SystemSampler {

    private struct CPUTicks {
        var user: UInt32
        var system: UInt32
        var nice: UInt32
        var idle: UInt32
    }

    private struct NetCounters {
        var rx: UInt32
        var tx: UInt32
    }

    private var previousTicks: [CPUTicks] = []
    private var lastCPUSampleTime: TimeInterval = -.infinity
    private var previousNet: [String: NetCounters] = [:]
    private var previousNetTime: TimeInterval?
    private var previousProcessTimes: [pid_t: UInt64] = [:]
    private var previousProcessTime: TimeInterval?

    private var cachedTopCPU: [ProcessStat] = []
    private var cachedTopMemory: [ProcessStat] = []
    private var lastProcessScan: TimeInterval = -.infinity
    private var processCount = 0

    private let processScanInterval: TimeInterval = 2.0
    private let pageSize: UInt64
    private let physicalMemory: UInt64

    init() {
        var size: vm_size_t = 0
        if host_page_size(mach_host_self(), &size) == KERN_SUCCESS {
            pageSize = UInt64(size)
        } else {
            pageSize = 16_384
        }

        var memory: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.memsize", &memory, &length, nil, 0) == 0, memory > 0 {
            physicalMemory = memory
        } else {
            physicalMemory = ProcessInfo.processInfo.physicalMemory
        }
    }

    // MARK: - 对外采样入口

    func sample(options: SampleOptions) -> Snapshot {
        let now = ProcessInfo.processInfo.systemUptime
        var snapshot = Snapshot()
        snapshot.date = Date()
        snapshot.uptime = now

        if options.cpu {
            if let cpu = sampleCPU(now: now) {
                snapshot.cpu = cpu.total
                snapshot.cpuUser = cpu.user
                snapshot.cpuSystem = cpu.system
                snapshot.perCore = cpu.cores
                snapshot.coreCount = cpu.cores.count
            }
        } else {
            previousTicks = []
            lastCPUSampleTime = -.infinity
        }

        if options.load {
            snapshot.load = sampleLoad()
        }

        if options.memory {
            snapshot.memory = sampleMemory()
        }

        if options.disk {
            snapshot.disk = sampleDisk()
        }

        if options.network {
            snapshot.network = sampleNetwork(now: now)
        } else {
            previousNet = [:]
            previousNetTime = nil
        }

        if options.processes, now - lastProcessScan >= processScanInterval - 0.25 {
            scanProcesses(now: now)
            lastProcessScan = now
        }
        snapshot.processCount = processCount
        snapshot.topCPU = cachedTopCPU
        snapshot.topMemory = cachedTopMemory

        return snapshot
    }

    // MARK: - CPU

    private func readCPUTicks() -> [CPUTicks]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info, cpuCount > 0 else { return nil }

        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: info)),
                vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            )
        }

        var ticks: [CPUTicks] = []
        ticks.reserveCapacity(Int(cpuCount))
        for index in 0..<Int(cpuCount) {
            let base = index * Int(CPU_STATE_MAX)
            ticks.append(
                CPUTicks(
                    user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                    system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                    nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]),
                    idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
                )
            )
        }
        return ticks
    }

    private func sampleCPU(now: TimeInterval) -> (total: Double, user: Double, system: Double, cores: [Double])? {
        guard let ticks = readCPUTicks() else { return nil }
        let gap = now - lastCPUSampleTime
        lastCPUSampleTime = now
        defer { previousTicks = ticks }

        // 首次采样、CPU 组件被临时关闭后重新开启时，旧 tick 已过期，先做一次基线。
        guard previousTicks.count == ticks.count, gap < 5 else {
            return (0, 0, 0, Array(repeating: 0, count: ticks.count))
        }

        var cores: [Double] = []
        cores.reserveCapacity(ticks.count)
        var totalBusy: Double = 0
        var totalAll: Double = 0
        var totalUser: Double = 0
        var totalSystem: Double = 0

        for index in ticks.indices {
            let old = previousTicks[index]
            let new = ticks[index]
            let user = UInt64(new.user &- old.user)
            let system = UInt64(new.system &- old.system)
            let nice = UInt64(new.nice &- old.nice)
            let idle = UInt64(new.idle &- old.idle)
            let busy = user &+ system &+ nice
            let all = busy &+ idle

            cores.append(all == 0 ? 0 : min(1, Double(busy) / Double(all)))
            totalBusy += Double(busy)
            totalAll += Double(all)
            totalUser += Double(user)
            totalSystem += Double(system &+ nice)
        }

        let total = totalAll > 0 ? min(1, totalBusy / totalAll) : 0
        let user = totalAll > 0 ? totalUser / totalAll : 0
        let system = totalAll > 0 ? totalSystem / totalAll : 0
        return (total, user, system, cores)
    }

    // MARK: - 内存

    private func sampleMemory() -> MemoryStats {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }

        var memory = MemoryStats(total: physicalMemory)
        if result == KERN_SUCCESS {
            let internalPages = UInt64(stats.internal_page_count)
            let purgeablePages = UInt64(stats.purgeable_count)
            let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0

            memory.app = appPages * pageSize
            memory.wired = UInt64(stats.wire_count) * pageSize
            memory.compressed = UInt64(stats.compressor_page_count) * pageSize
            memory.cached = (UInt64(stats.external_page_count) + purgeablePages) * pageSize
        }

        var swap = xsw_usage()
        var swapLength = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapLength, nil, 0) == 0 {
            memory.swapUsed = swap.xsu_used
            memory.swapTotal = swap.xsu_total
        }
        return memory
    }

    // MARK: - 磁盘

    private func sampleDisk() -> DiskStats {
        var fileSystem = statfs()
        guard statfs("/", &fileSystem) == 0 else { return DiskStats() }

        let blockSize = UInt64(fileSystem.f_bsize)
        let total = UInt64(fileSystem.f_blocks) * blockSize
        let free = min(total, UInt64(fileSystem.f_bavail) * blockSize)
        return DiskStats(total: total, free: free)
    }

    // MARK: - 网络

    private func readNetworkCounters() -> [String: NetCounters] {
        var counters: [String: NetCounters] = [:]
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return counters }
        defer { freeifaddrs(addresses) }

        var cursor = addresses
        while let entry = cursor {
            let flags = Int32(entry.pointee.ifa_flags)
            if (flags & IFF_UP) != 0,
               (flags & IFF_LOOPBACK) == 0,
               let data = entry.pointee.ifa_data {
                let name = String(cString: entry.pointee.ifa_name)
                let interfaceData = data.assumingMemoryBound(to: if_data.self).pointee
                counters[name] = NetCounters(rx: interfaceData.ifi_ibytes, tx: interfaceData.ifi_obytes)
            }
            cursor = entry.pointee.ifa_next
        }
        return counters
    }

    private func sampleNetwork(now: TimeInterval) -> NetworkStats {
        if let last = previousNetTime, now - last > 5 {
            previousNet = [:]
        }
        let counters = readNetworkCounters()
        defer {
            previousNet = counters
            previousNetTime = now
        }

        guard let lastTime = previousNetTime, now > lastTime + 0.05 else { return NetworkStats() }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        for (name, current) in counters {
            guard let old = previousNet[name] else { continue }
            // 32 位计数器会回绕，按位相减得到正确增量
            received &+= UInt64(current.rx &- old.rx)
            sent &+= UInt64(current.tx &- old.tx)
        }

        let elapsed = now - lastTime
        return NetworkStats(down: Double(received) / elapsed, up: Double(sent) / elapsed)
    }

    // MARK: - 负载

    private func sampleLoad() -> [Double] {
        var loads = [Double](repeating: 0, count: 3)
        let count = getloadavg(&loads, 3)
        if count <= 0 { return [0, 0, 0] }
        return loads
    }

    // MARK: - 进程

    private func scanProcesses(now: TimeInterval) {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return }

        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let listed = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard listed > 0 else { return }

        processCount = Int(listed)
        let elapsed = previousProcessTime.map { now - $0 } ?? 0
        // 面板长时间未打开时，旧采样点会让 CPU 百分比变成“长期平均值”，直接跳过一次。
        let canMeasureCPU = elapsed > 0.2 && elapsed < 15
        var nextTimes: [pid_t: UInt64] = [:]
        nextTimes.reserveCapacity(Int(listed))

        var cpuStats: [ProcessStat] = []
        var memoryStats: [ProcessStat] = []
        cpuStats.reserveCapacity(16)
        memoryStats.reserveCapacity(Int(listed))

        for index in 0..<Int(listed) {
            let pid = pids[index]
            guard pid > 0, let usage = Self.rusage(of: pid) else { continue }

            let totalTime = usage.ri_user_time &+ usage.ri_system_time
            nextTimes[pid] = totalTime

            let name = Self.name(of: pid)
            guard !name.isEmpty else { continue }

            if canMeasureCPU, let previous = previousProcessTimes[pid] {
                let delta = totalTime &- previous
                let cpu = Double(delta) / (elapsed * 1_000_000_000) * 100
                if cpu >= 0.05 {
                    cpuStats.append(ProcessStat(pid: pid, name: name, cpu: cpu, memory: usage.ri_phys_footprint))
                }
            }

            if usage.ri_phys_footprint > 0 {
                memoryStats.append(ProcessStat(pid: pid, name: name, cpu: 0, memory: usage.ri_phys_footprint))
            }
        }

        previousProcessTimes = nextTimes
        previousProcessTime = now

        cachedTopCPU = cpuStats
            .sorted { $0.cpu > $1.cpu }
            .prefix(5)
            .map { $0 }
        cachedTopMemory = memoryStats
            .sorted { $0.memory > $1.memory }
            .prefix(5)
            .map { $0 }
    }

    private static func rusage(of pid: pid_t) -> rusage_info_v2? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V2, rebound)
            }
        }
        return result == 0 ? info : nil
    }

    private static func name(of pid: pid_t) -> String {
        // proc_name 只能拿到约 32 字节，优先用可执行文件路径的最后一段
        var pathBuffer = [CChar](repeating: 0, count: 4_096)
        let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        if pathLength > 0 {
            let path = String(cString: pathBuffer)
            if let base = path.split(separator: "/").last, !base.isEmpty {
                return String(base)
            }
        }

        var buffer = [CChar](repeating: 0, count: 512)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : ""
    }
}
