import Foundation

/// 限时执行：到点立即返回 nil，不等底层网络请求自然超时。
/// 超时后底层任务会被取消，但调用方必须自行保留未确认的数据。
enum AsyncDeadline {
    static func run<T: Sendable>(
        seconds: Double,
        _ operation: @escaping @Sendable () async -> T
    ) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let flag = OnceFlag()

            let work = Task {
                let value = await operation()
                if flag.claim() { continuation.resume(returning: value) }
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                if flag.claim() {
                    work.cancel()
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

/// 线程安全的「只放行一次」标记。
/// NSLock 的 lock/unlock 在 async 上下文会被 Swift 6 判为错误，
/// 把加锁收进同步方法里，调用点就只剩一次普通方法调用。
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
