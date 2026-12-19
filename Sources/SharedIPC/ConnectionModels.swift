import Foundation

public enum ConnectionPhase: String, Codable, Sendable, Equatable {
    case idle
    case deviceDetected
    case waitingUserToggle
    case adbTriggering
    case negotiatingLink
    case configuringNetwork
    case connected
    case disconnecting
    case error
}

public enum USBProtocolMode: String, Codable, Sendable, Equatable {
    case rndis
    case cdcNcm
    case cdcEcm
}

public enum PFAnchorStatus: String, Codable, Sendable, Equatable {
    case inactive
    case active
    case error
}

public struct TUNInterfaceInfo: Codable, Sendable, Equatable, Hashable {
    public var interfaceName: String
    public var ownerName: String?
    public var ipv4Address: String?

    public init(interfaceName: String, ownerName: String? = nil, ipv4Address: String? = nil) {
        self.interfaceName = interfaceName
        self.ownerName = ownerName
        self.ipv4Address = ipv4Address
    }

    public var displayLabel: String {
        if let owner = ownerName?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty {
            return "\(owner) (\(interfaceName))"
        }
        return interfaceName
    }
}

public struct ConnectionSnapshot: Codable, Sendable, Equatable {
    public var phase: ConnectionPhase
    public var deviceName: String?
    public var usbSerial: String?
    public var locationID: UInt32?
    public var protocolMode: USBProtocolMode?
    public var interfaceName: String?
    public var ipv4Address: String?
    public var gatewayAddress: String?
    public var dnsServers: [String]
    public var primaryInterface: String?
    public var pfAnchorStatus: PFAnchorStatus
    public var activeTUNInterfaces: [TUNInterfaceInfo]
    public var lastErrorMessage: String?
    public var updatedAt: Date

    public var hasActiveTUN: Bool { !activeTUNInterfaces.isEmpty }
    public var primaryTUNInterface: TUNInterfaceInfo? { activeTUNInterfaces.first }

    public init(
        phase: ConnectionPhase = .idle,
        deviceName: String? = nil,
        usbSerial: String? = nil,
        locationID: UInt32? = nil,
        protocolMode: USBProtocolMode? = nil,
        interfaceName: String? = nil,
        ipv4Address: String? = nil,
        gatewayAddress: String? = nil,
        dnsServers: [String] = [],
        primaryInterface: String? = nil,
        pfAnchorStatus: PFAnchorStatus = .inactive,
        activeTUNInterfaces: [TUNInterfaceInfo] = [],
        lastErrorMessage: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.phase = phase
        self.deviceName = deviceName
        self.usbSerial = usbSerial
        self.locationID = locationID
        self.protocolMode = protocolMode
        self.interfaceName = interfaceName
        self.ipv4Address = ipv4Address
        self.gatewayAddress = gatewayAddress
        self.dnsServers = dnsServers
        self.primaryInterface = primaryInterface
        self.pfAnchorStatus = pfAnchorStatus
        self.activeTUNInterfaces = activeTUNInterfaces
        self.lastErrorMessage = lastErrorMessage
        self.updatedAt = updatedAt
    }

    public static let idle = ConnectionSnapshot(phase: .idle, updatedAt: Date(timeIntervalSince1970: 0))
}

public struct TrafficMetrics: Codable, Sendable, Equatable {
    public var rxBytesPerSecond: UInt64
    public var txBytesPerSecond: UInt64
    public var totalRxBytes: UInt64
    public var totalTxBytes: UInt64
    public var rxPackets: UInt64
    public var txPackets: UInt64
    public var drops: UInt64
    public var timestamp: Date

    public init(
        rxBytesPerSecond: UInt64 = 0,
        txBytesPerSecond: UInt64 = 0,
        totalRxBytes: UInt64 = 0,
        totalTxBytes: UInt64 = 0,
        rxPackets: UInt64 = 0,
        txPackets: UInt64 = 0,
        drops: UInt64 = 0,
        timestamp: Date = Date()
    ) {
        self.rxBytesPerSecond = rxBytesPerSecond
        self.txBytesPerSecond = txBytesPerSecond
        self.totalRxBytes = totalRxBytes
        self.totalTxBytes = totalTxBytes
        self.rxPackets = rxPackets
        self.txPackets = txPackets
        self.drops = drops
        self.timestamp = timestamp
    }
}

public enum WarningKind: String, Codable, Sendable, Equatable {
    case subnetOverlap
    case staleProxyConnections
    case manualToggleRequired
    case priorityDriftPaused
    case usbError
    case probeIssue
}

public struct DiagnosticWarning: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: WarningKind
    public var message: String
    public var suggestion: String?
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        kind: WarningKind,
        message: String,
        suggestion: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.message = message
        self.suggestion = suggestion
        self.timestamp = timestamp
    }
}

public struct ProbeResult: Codable, Sendable, Equatable {
    public var name: String
    public var reachable: Bool
    public var latencyMs: Double?
    public var detail: String?

    public init(
        name: String,
        reachable: Bool,
        latencyMs: Double? = nil,
        detail: String? = nil
    ) {
        self.name = name
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.detail = detail
    }
}

public struct DiagnosticsReport: Codable, Sendable, Equatable {
    public var directProbe: ProbeResult
    public var stackProbe: ProbeResult
    public var activeTUNInterfaces: [TUNInterfaceInfo]
    public var primaryInterface: String?
    public var pfAnchorStatus: PFAnchorStatus
    public var warnings: [DiagnosticWarning]
    public var generatedAt: Date

    public var hasActiveTUN: Bool { !activeTUNInterfaces.isEmpty }

    public init(
        directProbe: ProbeResult,
        stackProbe: ProbeResult,
        activeTUNInterfaces: [TUNInterfaceInfo] = [],
        primaryInterface: String? = nil,
        pfAnchorStatus: PFAnchorStatus = .inactive,
        warnings: [DiagnosticWarning] = [],
        generatedAt: Date = Date()
    ) {
        self.directProbe = directProbe
        self.stackProbe = stackProbe
        self.activeTUNInterfaces = activeTUNInterfaces
        self.primaryInterface = primaryInterface
        self.pfAnchorStatus = pfAnchorStatus
        self.warnings = warnings
        self.generatedAt = generatedAt
    }
}

public enum ADBTriggerOutcome: Codable, Sendable, Equatable {
    case succeeded
    case blockedFallbackSettings
    case unauthorized
    case adbMissing
    case timedOut
    case failed(String)
}
