import Darwin
import Dispatch
import Foundation
import HelperDaemonCore

private nonisolated(unsafe) var gRetainedRuntime: (DispatchQueueExecutor, HelperCoordinator)?

@main
struct HelperDaemonMain {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let args = Array(CommandLine.arguments.dropFirst())
        let executor = DispatchQueueExecutor()
        let coordinator = HelperCoordinator(executor: executor)
        gRetainedRuntime = (executor, coordinator)

        if args.contains("--cleanup-only") {
            let semaphore = DispatchSemaphore(value: 0)
            Task.detached(priority: .userInitiated) {
                await coordinator.cleanupOnly()
                semaphore.signal()
            }
            semaphore.wait()
            exit(0)
        }

        Task {
            await coordinator.start()
        }

        withExtendedLifetime((executor, coordinator)) {
            dispatchMain()
        }
    }
}
