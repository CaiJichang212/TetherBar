import Dispatch
import Foundation

/// Custom Swift Concurrency `SerialExecutor` pinned to a single serial `DispatchQueue`.
///
/// Binding `HelperCoordinator` to this executor allows C/IOKit/SystemConfiguration/DispatchSource
/// callbacks scheduled on `queue` to synchronously re-enter actor isolation with `assumeIsolated`.
public final class DispatchQueueExecutor: SerialExecutor, Sendable {
    public let queue: DispatchQueue

    public init(label: String = "com.androidusbmac.helper.control", qos: DispatchQoS = .userInitiated) {
        self.queue = DispatchQueue(label: label, qos: qos)
    }

    public init(queue: DispatchQueue) {
        self.queue = queue
    }

    public func enqueue(_ job: consuming ExecutorJob) {
        let unownedJob = UnownedJob(job)
        let executor = asUnownedSerialExecutor()
        queue.async {
            unownedJob.runSynchronously(on: executor)
        }
    }

    public func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        UnownedSerialExecutor(ordinary: self)
    }

    public func checkIsolated() {
        dispatchPrecondition(condition: .onQueue(queue))
    }

    public func schedule(_ work: @escaping @Sendable () -> Void) {
        queue.async(execute: work)
    }

    public func scheduleAfter(seconds: TimeInterval, _ work: @escaping @Sendable () -> Void) {
        queue.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    public func executeSynchronously(_ work: @Sendable () -> Void) {
        queue.sync(execute: work)
    }
}
