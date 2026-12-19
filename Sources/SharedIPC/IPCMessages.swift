import Foundation

public enum IPCCommand: Codable, Sendable, Equatable {
    case setEnabled(Bool)
    case updateConfig(AppConfig)
    case adbTriggerCompleted(ADBTriggerOutcome)
    case runDiagnostics
    case resetNetworkState
    case requestSnapshot
}

public struct IPCCommandEnvelope: Codable, Sendable, Equatable {
    public var requestID: UUID
    public var command: IPCCommand

    public init(requestID: UUID = UUID(), command: IPCCommand) {
        self.requestID = requestID
        self.command = command
    }
}

public enum IPCEvent: Codable, Sendable, Equatable {
    case stateChanged(ConnectionSnapshot)
    case adbTriggerRequested(usbSerial: String, locationID: UInt32)
    case metricsUpdated(TrafficMetrics)
    case warningRaised(DiagnosticWarning)
    case diagnosticsCompleted(DiagnosticsReport)
    case commandAck(requestID: UUID, ok: Bool, errorMessage: String?)
}

public struct IPCEventEnvelope: Codable, Sendable, Equatable {
    public var event: IPCEvent

    public init(event: IPCEvent) {
        self.event = event
    }
}
