import Foundation
import SharedIPC

enum DNSPolicyChoice: String, CaseIterable, Identifiable, Sendable {
    case publicDefault
    case custom
    case dhcp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .publicDefault:
            return "公网防穿透 (223.5.5.5, 119.29.29.29)"
        case .custom:
            return "自定义 IPv4 DNS"
        case .dhcp:
            return "继承 DHCP DNS"
        }
    }

    init(policy: DNSPolicy) {
        switch policy {
        case .publicDefault:
            self = .publicDefault
        case .custom:
            self = .custom
        case .dhcp:
            self = .dhcp
        }
    }

    func makePolicy(customAddresses: [String]) -> DNSPolicy {
        switch self {
        case .publicDefault:
            return .publicDefault
        case .custom:
            let cleaned = customAddresses.filter { !$0.isEmpty }
            return cleaned.isEmpty ? .publicDefault : .custom(cleaned)
        case .dhcp:
            return .dhcp
        }
    }
}
