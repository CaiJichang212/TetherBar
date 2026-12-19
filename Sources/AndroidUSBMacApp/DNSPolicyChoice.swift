import Foundation
import SharedIPC

enum DNSPolicyChoice: String, CaseIterable, Identifiable, Sendable {
    case publicGlobal
    case publicChina
    case dhcp
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .publicGlobal:
            return "全球公网 (\(DNSPolicy.globalPublicServers.joined(separator: ", ")))"
        case .publicChina:
            return "中国公网 (\(DNSPolicy.chinaPublicServers.joined(separator: ", ")))"
        case .dhcp:
            return "跟随手机 DHCP"
        case .custom:
            return "自定义 DNS"
        }
    }

    init(policy: DNSPolicy) {
        switch policy {
        case .publicGlobal:
            self = .publicGlobal
        case .publicChina:
            self = .publicChina
        case .custom:
            self = .custom
        case .dhcp:
            self = .dhcp
        }
    }

    func makePolicy(customAddresses: [String]) -> DNSPolicy {
        switch self {
        case .publicGlobal:
            return .publicGlobal
        case .publicChina:
            return .publicChina
        case .dhcp:
            return .dhcp
        case .custom:
            let cleaned = customAddresses.filter { !$0.isEmpty }
            return cleaned.isEmpty ? DNSPolicy.localeDefault() : .custom(cleaned)
        }
    }
}
