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
        var name: String
        var rx: UInt32
        var tx: UInt32
    }

    private var previousTicks: [CPUTicks] = []
    private var lastCPUSampleTime: TimeInterval = -.infinity
    private var previousNet: [NetCounters] = []
    private var previousNetTime: TimeInterval?

    private var cachedDisk = DiskStats()
    private var lastDiskSample: TimeInterval = -.infinity
    private let diskSampleInterval: TimeInterval = 30

#if !APP_STORE
    private struct ProcessCandidate {
        let pid: pid_t
        let cpu: Double
        let memory: UInt64
    }

    private var previousProcessTimes: [pid_t: UInt64] = [:]
    private var previousProcessTime: TimeInterval?

    private var cachedTopCPU: [ProcessStat] = []
    private var cachedTopMemory: [ProcessStat] = []
    private var lastProcessScan: TimeInterval = -.infinity
    private var processCount = 0

    private var cachedProcessNames: [pid_t: String] = [:]
    private var lastNameCacheReset: TimeInterval = -.infinity
    private let nameCacheLifetime: TimeInterval = 120

    private var cachedTotalProcessCount = 0
    private var lastTotalProcessCountSample: TimeInterval = -.infinity
    private let totalProcessCountInterval: TimeInterval = 30

    private let processScanInterval: TimeInterval = 2.0
#endif

    private let pageSize: UInt64
    private let physicalMemory: UInt64

#if DEBUG
    struct Diagnostics {
        var sampleCount = 0
        var processScanCount = 0
        var lastProcessScanDuration: TimeInterval = 0
        var totalProcessScanDuration: TimeInterval = 0
        var processListCalls = 0
        var rusageCalls = 0
        var pathCalls = 0
        var lastScanProcessListCalls = 0
        var lastScanRusageCalls = 0
        var lastScanPathCalls = 0
        var lastScanListDuration: TimeInterval = 0
        var lastScanRusageDuration: TimeInterval = 0
        var lastScanRankDuration: TimeInterval = 0
    }

    private(set) var diagnostics = Diagnostics()
#endif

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

#if DEBUG
        diagnostics.sampleCount += 1
#endif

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
            // 磁盘容量变化极慢，面板打开时每 30 秒刷新一次即可。
            if now - lastDiskSample >= diskSampleInterval {
                cachedDisk = sampleDisk()
                lastDiskSample = now
            }
            snapshot.disk = cachedDisk
        }

        if options.network {
            snapshot.network = sampleNetwork(now: now)
        } else {
            previousNet = []
            previousNetTime = nil
        }

#if !APP_STORE
        if options.rankings.enabled {
            if now - lastProcessScan >= processScanInterval - 0.25 {
                scanProcesses(now: now, limit: options.rankings.limit)
                lastProcessScan = now
            }
            snapshot.processCount = processCount
            snapshot.topCPU = cachedTopCPU
            snapshot.topMemory = cachedTopMemory
        } else if !cachedTopCPU.isEmpty || !cachedTopMemory.isEmpty || processCount > 0 {
            // 只清掉给 UI 看的结果，保留上一轮 CPU 时间；短时间内重新打开排行时
            // 第一轮扫描就能算出 CPU，不必等第二个扫描周期。超过 15 秒的陈旧基线
            // 会被 scanProcesses 里的 canMeasureCPU 自动丢弃。
            clearCachedProcessResults()
        }
#endif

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

    private func readNetworkCounters() -> [NetCounters] {
        var counters: [String: NetCounters] = [:]
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return [] }
        defer { freeifaddrs(addresses) }

        var cursor = addresses
        while let entry = cursor {
            let flags = Int32(entry.pointee.ifa_flags)
            if (flags & IFF_UP) != 0,
               (flags & IFF_LOOPBACK) == 0,
               let address = entry.pointee.ifa_addr,
               Int32(address.pointee.sa_family) == AF_LINK,
               let data = entry.pointee.ifa_data {
                let name = String(cString: entry.pointee.ifa_name)
                let interfaceData = data.assumingMemoryBound(to: if_data.self).pointee
                counters[name] = NetCounters(
                    name: name,
                    rx: interfaceData.ifi_ibytes,
                    tx: interfaceData.ifi_obytes
                )
            }
            cursor = entry.pointee.ifa_next
        }
        // getifaddrs 的顺序不保证稳定；按名字排序后用“位置 + 名字”双重匹配。
        return counters.values.sorted { $0.name < $1.name }
    }

    private func sampleNetwork(now: TimeInterval) -> NetworkStats {
        if let last = previousNetTime, now - last > 5 {
            previousNet = []
        }
        let counters = readNetworkCounters()
        defer {
            previousNet = counters
            previousNetTime = now
        }

        guard let lastTime = previousNetTime, now > lastTime + 0.05 else { return NetworkStats() }

        var previousByName: [String: NetCounters] = [:]
        previousByName.reserveCapacity(previousNet.count)
        for counter in previousNet {
            previousByName[counter.name] = counter
        }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        for (index, current) in counters.enumerated() {
            // 接口集合不变时位置匹配最快；接口增删或重排则回退到名字匹配。
            let old: NetCounters?
            if index < previousNet.count, previousNet[index].name == current.name {
                old = previousNet[index]
            } else {
                old = previousByName[current.name]
            }
            guard let old else { continue }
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

#if !APP_STORE
    private func clearCachedProcessResults() {
        cachedTopCPU = []
        cachedTopMemory = []
        processCount = 0
        lastProcessScan = -.infinity
    }

    private final class ProcessScanPart {
        var nextTimes: [pid_t: UInt64] = [:]
        var cpuCandidates: [ProcessCandidate] = []
        var memoryCandidates: [ProcessCandidate] = []
        var rusageCalls = 0

        init(capacity: Int) {
            nextTimes.reserveCapacity(capacity)
            cpuCandidates.reserveCapacity(capacity)
            memoryCandidates.reserveCapacity(capacity)
        }
    }

    private func scanProcesses(now: TimeInterval, limit: Int) {
        let startedAt = DispatchTime.now().uptimeNanoseconds
#if DEBUG
        let listCallsBefore = diagnostics.processListCalls
        let rusageCallsBefore = diagnostics.rusageCalls
        let pathCallsBefore = diagnostics.pathCalls
#endif
        // 进程数仍显示整机总数，但排行只扫描当前用户有权读取的 PID（约 650 个）。
        // 这样避免对 300 个必然 rusage 失败的 root 进程做无谓 syscall。
        if now - lastTotalProcessCountSample >= totalProcessCountInterval {
            let total = proc_listallpids(nil, 0)
#if DEBUG
            diagnostics.processListCalls += 1
#endif
            if total > 0 {
                cachedTotalProcessCount = Int(total)
            }
            lastTotalProcessCountSample = now
        }

        var pids = [pid_t](repeating: 0, count: 2048)
        var listed: Int32 = 0
        while true {
            let bytes = proc_listpids(UInt32(PROC_UID_ONLY), UInt32(getuid()), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
#if DEBUG
            diagnostics.processListCalls += 1
#endif
            listed = bytes / Int32(MemoryLayout<pid_t>.size)
            if listed < Int32(pids.count) { break }
            pids = [pid_t](repeating: 0, count: pids.count * 2)
        }
        guard listed > 0 else { return }
#if DEBUG
        let listEndedAt = DispatchTime.now().uptimeNanoseconds
#endif

        processCount = cachedTotalProcessCount > 0 ? cachedTotalProcessCount : Int(listed)
        let elapsed = previousProcessTime.map { now - $0 } ?? 0
        // 面板长时间未打开时，旧采样点会让 CPU 百分比变成“长期平均值”，直接跳过一次。
        let canMeasureCPU = elapsed > 0.2 && elapsed < 15
        let listedCount = Int(listed)
        let previousSnapshot = previousProcessTimes
        let capturedPids = pids
        let workerCount = min(8, max(2, ProcessInfo.processInfo.activeProcessorCount))
        let partials = (0..<workerCount).map { _ in
            ProcessScanPart(capacity: listedCount / workerCount + 64)
        }

        // 对约 650 个用户 PID 调 proc_pid_rusage，在冷唤醒后会明显变慢；按核心拆成多份，
        // 每份只写自己的 partial，最后在主线程合并。实测比全量串行快一个数量级。
        DispatchQueue.concurrentPerform(iterations: workerCount) { worker in
            let partial = partials[worker]
            // 交错分片，避免个别慢进程集中到同一个 worker 造成长尾。
            for index in stride(from: worker, to: listedCount, by: workerCount) {
                let pid = capturedPids[index]
                guard pid > 0 else { continue }
                partial.rusageCalls += 1
                guard let usage = self.rusage(of: pid) else { continue }

                let totalTime = usage.ri_user_time &+ usage.ri_system_time
                partial.nextTimes[pid] = totalTime
                let footprint = usage.ri_phys_footprint

                if canMeasureCPU, let previous = previousSnapshot[pid] {
                    let delta = totalTime &- previous
                    let cpu = Double(delta) / (elapsed * 1_000_000_000) * 100
                    partial.cpuCandidates.append(
                        ProcessCandidate(pid: pid, cpu: cpu, memory: footprint)
                    )
                }

                if footprint > 0 {
                    partial.memoryCandidates.append(
                        ProcessCandidate(pid: pid, cpu: 0, memory: footprint)
                    )
                }
            }
        }

        var nextTimes: [pid_t: UInt64] = [:]
        nextTimes.reserveCapacity(listedCount)
        var cpuCandidates: [ProcessCandidate] = []
        var memoryCandidates: [ProcessCandidate] = []
        cpuCandidates.reserveCapacity(workerCount * limit)
        memoryCandidates.reserveCapacity(workerCount * limit)
        var rusageCalls = 0
        for partial in partials {
            nextTimes.merge(partial.nextTimes) { current, _ in current }
            // 每个 worker 只保留自己分片的 Top-N，主线程只需合并最多 8×N 条，
            // 既减少拷贝，也保证全局 Top-N 不会漏。
            cpuCandidates.append(contentsOf: partial.cpuCandidates
                .sorted { $0.cpu > $1.cpu }
                .prefix(limit))
            memoryCandidates.append(contentsOf: partial.memoryCandidates
                .sorted { $0.memory > $1.memory }
                .prefix(limit))
            rusageCalls += partial.rusageCalls
        }

        previousProcessTimes = nextTimes
        previousProcessTime = now
#if DEBUG
        diagnostics.rusageCalls += rusageCalls
        let rusageEndedAt = DispatchTime.now().uptimeNanoseconds
#endif

        let rankedCPU = Array(cpuCandidates
            .sorted { $0.cpu > $1.cpu }
            .prefix(limit))
        let rankedMemory = Array(memoryCandidates
            .sorted { $0.memory > $1.memory }
            .prefix(limit))

        var selectedForNames = Set(rankedCPU.map(\.pid))
        selectedForNames.formUnion(rankedMemory.map(\.pid))
        if now - lastNameCacheReset >= nameCacheLifetime {
            cachedProcessNames.removeAll(keepingCapacity: true)
            lastNameCacheReset = now
        }
        var names: [pid_t: String] = [:]
        names.reserveCapacity(selectedForNames.count)
        var unresolvedNames: [pid_t] = []
        for pid in selectedForNames {
            if let cached = cachedProcessNames[pid], !cached.isEmpty {
                names[pid] = cached
            } else {
                unresolvedNames.append(pid)
            }
        }
#if DEBUG
        diagnostics.pathCalls += unresolvedNames.count
#endif
        for pid in unresolvedNames {
            let value = name(of: pid)
            names[pid] = value
            if !value.isEmpty {
                cachedProcessNames[pid] = value
            }
        }

        cachedTopCPU = rankedCPU.map {
            ProcessStat(
                pid: $0.pid,
                name: resolvedName(names[$0.pid], pid: $0.pid),
                cpu: $0.cpu,
                memory: $0.memory
            )
        }
        cachedTopMemory = rankedMemory.map {
            ProcessStat(
                pid: $0.pid,
                name: resolvedName(names[$0.pid], pid: $0.pid),
                cpu: $0.cpu,
                memory: $0.memory
            )
        }

#if DEBUG
        let duration = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000
        diagnostics.processScanCount += 1
        diagnostics.lastProcessScanDuration = duration
        diagnostics.totalProcessScanDuration += duration
        diagnostics.lastScanProcessListCalls = diagnostics.processListCalls - listCallsBefore
        diagnostics.lastScanRusageCalls = diagnostics.rusageCalls - rusageCallsBefore
        diagnostics.lastScanPathCalls = diagnostics.pathCalls - pathCallsBefore
        diagnostics.lastScanListDuration = Double(listEndedAt - startedAt) / 1_000_000
        diagnostics.lastScanRusageDuration = Double(rusageEndedAt - listEndedAt) / 1_000_000
        diagnostics.lastScanRankDuration = Double(DispatchTime.now().uptimeNanoseconds - rusageEndedAt) / 1_000_000
#endif
    }

    private func resolvedName(_ name: String?, pid: pid_t) -> String {
        if let name, !name.isEmpty { return name }
        return "PID \(pid)"
    }

    @inline(__always)
    private func rusage(of pid: pid_t) -> rusage_info_v2? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V2, rebound)
            }
        }
        return result == 0 ? info : nil
    }

    private func name(of pid: pid_t) -> String {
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
#endif
}
