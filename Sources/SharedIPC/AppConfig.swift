import Foundation

public enum DNSPolicy: Codable, Sendable, Equatable {
    case publicDefault
    case custom([String])
    case dhcp

    public static let defaultPublicServers: [String] = ["223.5.5.5", "119.29.29.29"]

    public var resolvedAddresses: [String] {
        switch self {
        case .publicDefault:
            return Self.defaultPublicServers
        case .custom(let addresses):
            return addresses
        case .dhcp:
            return []
        }
    }
}

public struct AppConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var keepHighestPriority: Bool
    public var dnsPolicy: DNSPolicy
    public var enablePFIPv6Protection: Bool
    public var enableADBAutoTrigger: Bool
    public var customADBPath: String?
    public var showSpeedInMenuBar: Bool

    public init(
        enabled: Bool = true,
        keepHighestPriority: Bool = true,
        dnsPolicy: DNSPolicy = .publicDefault,
        enablePFIPv6Protection: Bool = true,
        enableADBAutoTrigger: Bool = false,
        customADBPath: String? = nil,
        showSpeedInMenuBar: Bool = false
    ) {
        self.enabled = enabled
        self.keepHighestPriority = keepHighestPriority
        self.dnsPolicy = dnsPolicy
        self.enablePFIPv6Protection = enablePFIPv6Protection
        self.enableADBAutoTrigger = enableADBAutoTrigger
        self.customADBPath = customADBPath
        self.showSpeedInMenuBar = showSpeedInMenuBar
    }

    public static let `default` = AppConfig()
}
