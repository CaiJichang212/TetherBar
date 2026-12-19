import Foundation

public enum IPCConstants {
    public static let socketPath = "/var/run/android-usb-mac.sock"
    public static let pfAnchorName = "com.apple/com.androidusbmac"
}

public enum DNSPolicy: Codable, Sendable, Equatable {
    case publicGlobal
    case publicChina
    case custom([String])
    case dhcp

    public static let globalPublicServers: [String] = ["1.1.1.1", "8.8.8.8"]
    public static let chinaPublicServers: [String] = ["223.5.5.5", "119.29.29.29"]

    public static func localeDefault(locale: Locale = .current) -> DNSPolicy {
        if locale.region?.identifier.uppercased() == "CN" {
            return .publicChina
        }
        return .publicGlobal
    }

    public var resolvedAddresses: [String] {
        switch self {
        case .publicGlobal:
            return Self.globalPublicServers
        case .publicChina:
            return Self.chinaPublicServers
        case .custom(let addresses):
            return addresses
        case .dhcp:
            return []
        }
    }

    private enum CodingKeys: String, CodingKey {
        case publicGlobal
        case publicChina
        case publicDefault
        case custom
        case dhcp
    }

    private enum CustomCodingKeys: String, CodingKey {
        case _0
    }

    private enum EmptyCodingKeys: CodingKey {}

    public init(from decoder: Decoder) throws {
        if let singleValue = try? decoder.singleValueContainer(),
           let raw = try? singleValue.decode(String.self) {
            switch raw {
            case "publicGlobal":
                self = .publicGlobal
                return
            case "publicChina", "publicDefault":
                self = .publicChina
                return
            case "dhcp":
                self = .dhcp
                return
            default:
                throw DecodingError.dataCorruptedError(
                    in: singleValue,
                    debugDescription: "Unknown DNSPolicy string value: \(raw)"
                )
            }
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.publicGlobal) {
            self = .publicGlobal
        } else if container.contains(.publicChina) || container.contains(.publicDefault) {
            self = .publicChina
        } else if container.contains(.dhcp) {
            self = .dhcp
        } else if container.contains(.custom) {
            if let nested = try? container.nestedContainer(keyedBy: CustomCodingKeys.self, forKey: .custom),
               let addresses = try? nested.decode([String].self, forKey: ._0) {
                self = .custom(addresses)
            } else {
                let addresses = try container.decode([String].self, forKey: .custom)
                self = .custom(addresses)
            }
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unsupported DNSPolicy payload"
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .publicGlobal:
            _ = container.nestedContainer(keyedBy: EmptyCodingKeys.self, forKey: .publicGlobal)
        case .publicChina:
            _ = container.nestedContainer(keyedBy: EmptyCodingKeys.self, forKey: .publicChina)
        case .dhcp:
            _ = container.nestedContainer(keyedBy: EmptyCodingKeys.self, forKey: .dhcp)
        case .custom(let addresses):
            var nested = container.nestedContainer(keyedBy: CustomCodingKeys.self, forKey: .custom)
            try nested.encode(addresses, forKey: ._0)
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
        dnsPolicy: DNSPolicy = DNSPolicy.localeDefault(),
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
