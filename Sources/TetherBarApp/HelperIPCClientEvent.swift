import Foundation
import SharedIPC

enum HelperIPCClientEvent: Sendable {
    case connectionStateChanged(Bool)
    case received(IPCEvent)
}
