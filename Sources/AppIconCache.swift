#if !APP_STORE
import AppKit

/// 进程 / 应用图标缓存。
/// - 只在排行展开时由 UI 预热；
/// - 解析在后台串行队列完成，主线程只接收结果并赋值；
/// - 结果（含“没有图标”）都会缓存，避免每秒重复查询 LaunchServices。
final class AppIconCache {
    static let shared = AppIconCache()

    private enum Entry {
        case icon(NSImage)
        case missing
    }

    private let queue = DispatchQueue(label: "com.deepseek.syspeek.appicons", qos: .utility)
    private var cache: [pid_t: Entry] = [:]
    private var pending: [pid_t: [(NSImage?) -> Void]] = [:]

#if DEBUG
    private(set) var resolveCount = 0
    private(set) var requestCount = 0
#endif

    private init() {}

    /// 主线程同步读取已经缓存的结果；未解析时返回 nil，由 prewarm 异步补齐。
    func cachedIcon(for pid: pid_t) -> NSImage? {
        if case let .icon(image)? = cache[pid] {
            return image
        }
        return nil
    }

    /// 预热一组进程图标。completion 固定在主线程调用；同一 PID 的并发请求会合并。
    func prewarm(pids: [pid_t], completion: @escaping (pid_t, NSImage?) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))

        var seen = Set<pid_t>()
        var toResolve: [pid_t] = []

        for pid in pids where seen.insert(pid).inserted {
#if DEBUG
            requestCount += 1
#endif
            if let entry = cache[pid] {
                switch entry {
                case let .icon(image):
                    completion(pid, image)
                case .missing:
                    completion(pid, nil)
                }
                continue
            }

            let isNew = pending[pid] == nil
            pending[pid, default: []].append { image in
                completion(pid, image)
            }
            if isNew {
                toResolve.append(pid)
            }
        }

        for pid in toResolve {
            resolve(pid)
        }
    }

#if DEBUG
    /// 离屏截图用：在主线程跑一小段 run loop，等后台图标回调完成。
    func flushForPreview(timeout: TimeInterval = 1.0) {
        dispatchPrecondition(condition: .onQueue(.main))
        let deadline = Date().addingTimeInterval(timeout)
        while !pending.isEmpty, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }
#endif

    private func resolve(_ pid: pid_t) {
        queue.async { [weak self] in
            guard let self else { return }
            let icon = Self.loadIcon(pid: pid)
            DispatchQueue.main.async {
#if DEBUG
                self.resolveCount += 1
#endif
                self.cache[pid] = icon.map(Entry.icon) ?? .missing
                let callbacks = self.pending.removeValue(forKey: pid) ?? []
                for callback in callbacks {
                    callback(icon)
                }
            }
        }
    }

    /// 在后台队列执行。`NSRunningApplication` 的图标查询不涉及 libproc，
    /// App Store 版不会编译本文件。
    private static func loadIcon(pid: pid_t) -> NSImage? {
        guard let application = NSRunningApplication(processIdentifier: pid) else {
            return nil
        }
        guard let icon = application.icon, icon.size.width > 0 else {
            return nil
        }
        return icon
    }
}
#endif
