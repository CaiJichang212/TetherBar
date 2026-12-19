import Dispatch
import Foundation
import HelperDaemonCore

@main
struct HelperDaemonMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let executor = DispatchQueueExecutor()
        let coordinator = HelperCoordinator(executor: executor)

        if args.contains("--cleanup-only") {
            let semaphore = DispatchSemaphore(value: 0)
            Task {
                await coordinator.cleanupOnly()
                semaphore.signal()
            }
            semaphore.wait()
            exit(0)
        }

        Task {
            await coordinator.start()
        }

        dispatchMain()
    }
}
