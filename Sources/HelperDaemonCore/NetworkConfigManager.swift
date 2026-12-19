import CoreFoundation
import Darwin
import Foundation
import SharedIPC
import SystemConfiguration

public struct IPv4InterfaceInfo: Sendable, Equatable {
    public var name: String
    public var address: UInt32
    public var netmask: UInt32
    public var isUp: Bool
    public var isRunning: Bool
    public var isLoopback: Bool

    public init(
        name: String,
        address: UInt32,
        netmask: UInt32,
        isUp: Bool = true,
        isRunning: Bool = true,
        isLoopback: Bool = false
    ) {
        self.name = name
        self.address = address
        self.netmask = netmask
        self.isUp = isUp
        self.isRunning = isRunning
        self.isLoopback = isLoopback
    }

    public var addressString: String {
        Self.formatIPv4(address)
    }

    public var netmaskString: String {
        Self.formatIPv4(netmask)
    }

    public static func parseIPv4(_ string: String) -> UInt32? {
        var addr = in_addr()
        guard inet_pton(AF_INET, string, &addr) == 1 else {
            return nil
        }
        return UInt32(bigEndian: addr.s_addr)
    }

    public static func formatIPv4(_ hostOrderValue: UInt32) -> String {
        var addr = in_addr(s_addr: hostOrderValue.bigEndian)
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
            return "0.0.0.0"
        }
        return buffer.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return "0.0.0.0" }
            let length = strnlen(base, ptr.count)
            let bytes = UnsafeRawBufferPointer(start: base, count: length)
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

public struct PriorityDriftBreaker: Sendable, Equatable {
    public let windowSeconds: TimeInterval
    public let maxTriggers: Int
    private var timestamps: [Date] = []
    public private(set) var isPaused: Bool = false

    public init(windowSeconds: TimeInterval = 30.0, maxTriggers: Int = 3) {
        self.windowSeconds = windowSeconds
        self.maxTriggers = maxTriggers
    }

    public mutating func recordReorder(at date: Date = Date()) -> Bool {
        let cutoff = date.addingTimeInterval(-windowSeconds)
        timestamps.removeAll { $0 < cutoff }
        timestamps.append(date)
        if timestamps.count >= maxTriggers {
            isPaused = true
        }
        return isPaused
    }

    public mutating func reset() {
        timestamps.removeAll()
        isPaused = false
    }
}

public struct DHCPState: Sendable, Equatable {
    public var ipv4Address: String
    public var gatewayAddress: String?
    public var dnsServers: [String]

    public init(ipv4Address: String, gatewayAddress: String? = nil, dnsServers: [String] = []) {
        self.ipv4Address = ipv4Address
        self.gatewayAddress = gatewayAddress
        self.dnsServers = dnsServers
    }
}

public enum NetworkConfigError: Error, Sendable, Equatable {
    case preferencesCreateFailed
    case preferencesLockFailed
    case preferencesCommitFailed(String)
    case currentSetUnavailable
    case nativeServiceNotFound(String)
    case dhcpTimedOut(uuid: String, interface: String)
    case pfEnableFailed(String)
}

public enum LoopbackProxyFilter {
    private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

    public static func isLoopbackHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return loopbackHosts.contains(normalized)
    }

    /// Returns a cloned proxy dictionary only when at least one enabled proxy
    /// points at localhost / 127.0.0.1 / ::1 (e.g. local proxy client system proxy mode).
    public static func filterLoopbackProxies(_ rawProxies: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        var hasLoopback = false

        let specs: [(enableKey: String, hostKey: String, portKey: String)] = [
            ("HTTPEnable", "HTTPProxy", "HTTPPort"),
            ("HTTPSEnable", "HTTPSProxy", "HTTPSPort"),
            ("SOCKSEnable", "SOCKSProxy", "SOCKSPort"),
        ]

        for spec in specs {
            let enabled = intValue(rawProxies[spec.enableKey]) == 1
            guard enabled,
                  let host = rawProxies[spec.hostKey] as? String,
                  isLoopbackHost(host)
            else {
                continue
            }
            hasLoopback = true
            result[spec.enableKey] = 1
            result[spec.hostKey] = host
            if let port = rawProxies[spec.portKey] {
                result[spec.portKey] = port
            }
        }

        if hasLoopback {
            if let exceptions = rawProxies["ExceptionsList"] {
                result["ExceptionsList"] = exceptions
            }
            if let excludeSimple = rawProxies["ExcludeSimpleHostnames"] {
                result["ExcludeSimpleHostnames"] = excludeSimple
            }
        }

        return result
    }

    /// Pure Swift value-type variant for deterministic unit testing.
    public static func filterLoopbackProxyStrings(_ rawProxies: [String: String]) -> [String: String] {
        var boxed: [String: Any] = [:]
        for (key, value) in rawProxies {
            if let intVal = Int(value), key.hasSuffix("Enable") || key.hasSuffix("Port") {
                boxed[key] = intVal
            } else {
                boxed[key] = value
            }
        }
        let filtered = filterLoopbackProxies(boxed)
        var out: [String: String] = [:]
        for (key, value) in filtered {
            out[key] = String(describing: value)
        }
        return out
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let intVal = value as? Int {
            return intVal
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let string = value as? String {
            return Int(string)
        }
        return nil
    }
}

public final class NetworkConfigManager: Sendable {
    public static let serviceDisplayName = "Android-USB-Mac"
    public static let pfAnchorName = IPCConstants.pfAnchorName
    public static let pfIPv6BlockRule = "block return out quick inet6 from any to { 2000::/3, 64:ff9b::/96 }\n"
    public static let defaultDHCPTimeoutSeconds: TimeInterval = 15.0

    private let commandRunner: any CommandRunning
    private let preferencesName: String

    public init(
        commandRunner: any CommandRunning = ProcessCommandRunner(),
        preferencesName: String = "com.androidusbmac.helper"
    ) {
        self.commandRunner = commandRunner
        self.preferencesName = preferencesName
    }

    // MARK: - Pure Testable Helpers

    public static func parsePFToken(from stderr: String) -> String? {
        let pattern = #"Token\s*:\s*([0-9]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        let range = NSRange(stderr.startIndex..<stderr.endIndex, in: stderr)
        guard let match = regex.firstMatch(in: stderr, options: [], range: range),
              let tokenRange = Range(match.range(at: 1), in: stderr)
        else {
            return nil
        }
        return String(stderr[tokenRange])
    }

    public static func subnetsOverlap(_ lhs: IPv4InterfaceInfo, _ rhs: IPv4InterfaceInfo) -> Bool {
        guard lhs.address != 0, rhs.address != 0, lhs.netmask != 0, rhs.netmask != 0 else {
            return false
        }
        let commonMask = min(lhs.netmask, rhs.netmask)
        return (lhs.address & commonMask) == (rhs.address & commonMask)
    }

    public static func findOverlappingInterfaces(
        targetName: String,
        interfaces: [IPv4InterfaceInfo]
    ) -> [IPv4InterfaceInfo] {
        guard let target = interfaces.first(where: { $0.name == targetName }) else {
            return []
        }
        return interfaces.filter { candidate in
            candidate.name != targetName &&
                !candidate.isLoopback &&
                candidate.isUp &&
                candidate.isRunning &&
                subnetsOverlap(target, candidate)
        }
    }

    public static func cleanupSetIDs(registeredSetID: String, currentSetID: String?) -> [String] {
        var result: [String] = []
        if !registeredSetID.isEmpty {
            result.append(registeredSetID)
        }
        if let currentSetID, !currentSetID.isEmpty, !result.contains(currentSetID) {
            result.append(currentSetID)
        }
        return result
    }

    public static func readActiveIPv4Interfaces() -> [IPv4InterfaceInfo] {
        var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrsPtr) == 0, let first = ifaddrsPtr else {
            return []
        }
        defer { freeifaddrs(first) }

        var results: [IPv4InterfaceInfo] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  let maskAddr = current.pointee.ifa_netmask,
                  maskAddr.pointee.sa_family == UInt8(AF_INET)
            else {
                continue
            }

            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            let name = String(cString: current.pointee.ifa_name)
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            let mask = maskAddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }

            results.append(
                IPv4InterfaceInfo(
                    name: name,
                    address: ip,
                    netmask: mask,
                    isUp: isUp,
                    isRunning: isRunning,
                    isLoopback: isLoopback
                )
            )
        }
        return results
    }

    // MARK: - PF Sub-Anchor Control (NEVER calls `pfctl -d`)

    public func enablePFAnchor() -> Result<String?, NetworkConfigError> {
        let ruleData = Data(Self.pfIPv6BlockRule.utf8)
        let output = commandRunner.run(
            executable: "/sbin/pfctl",
            arguments: ["-E", "-a", Self.pfAnchorName, "-f", "-"],
            stdinData: ruleData
        )
        guard output.exitCode == 0 else {
            return .failure(.pfEnableFailed(output.stderr.isEmpty ? "exit \(output.exitCode)" : output.stderr))
        }
        return .success(Self.parsePFToken(from: output.stderr))
    }

    public func teardownPFAnchor(token: String?) {
        _ = commandRunner.run(
            executable: "/sbin/pfctl",
            arguments: ["-a", Self.pfAnchorName, "-F", "all"]
        )
        if let token, !token.isEmpty {
            // Release reference count token; ignore EINVAL when token expired after reboot.
            _ = commandRunner.run(
                executable: "/sbin/pfctl",
                arguments: ["-X", token]
            )
        }
    }

    // MARK: - SCDynamicStore Read Helpers

    public func readPrimaryInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, preferencesName as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else {
            return nil
        }
        return dict["PrimaryInterface"] as? String
    }

    public func readGlobalProxies() -> [String: Any] {
        guard let store = SCDynamicStoreCreate(nil, preferencesName as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/Proxies" as CFString) as? [String: Any]
        else {
            return [:]
        }
        return dict
    }

    public func readServiceOrderTopUUID() -> String? {
        guard let prefs = SCPreferencesCreate(nil, preferencesName as CFString, nil),
              let setID = currentSetID(in: prefs)
        else {
            return nil
        }
        return readServiceOrder(in: prefs, setID: setID).first
    }

    public func readCurrentSetID() -> String? {
        guard let prefs = SCPreferencesCreate(nil, preferencesName as CFString, nil) else {
            return nil
        }
        return currentSetID(in: prefs)
    }

    public func readDHCPState(serviceUUID: String) -> DHCPState? {
        guard let store = SCDynamicStoreCreate(nil, preferencesName as CFString, nil, nil),
              let ipv4Dict = SCDynamicStoreCopyValue(
                store,
                "State:/Network/Service/\(serviceUUID)/IPv4" as CFString
              ) as? [String: Any],
              let addresses = ipv4Dict["Addresses"] as? [String],
              let firstIP = addresses.first,
              !firstIP.isEmpty,
              !firstIP.hasPrefix("169.254.")
        else {
            return nil
        }

        let gateway = ipv4Dict["Router"] as? String
        let dnsDict = SCDynamicStoreCopyValue(
            store,
            "State:/Network/Service/\(serviceUUID)/DNS" as CFString
        ) as? [String: Any]
        let dnsServers = dnsDict?["ServerAddresses"] as? [String] ?? []
        return DHCPState(ipv4Address: firstIP, gatewayAddress: gateway, dnsServers: dnsServers)
    }

    // MARK: - SCPreferences Triplet Registration & Borrowed Native Service

    /// Registers a persistent SCPreferences triplet for an owned virtual `fethX` interface.
    /// Zero modification to existing physical interfaces. Never calls `ipconfig set <fethX> DHCP`.
    public func registerOwnedVirtualService(
        hostIf: String,
        bpfIf: String,
        dnsPolicy: DNSPolicy,
        disableIPv6: Bool = false
    ) throws -> (setID: String, ownership: ServiceOwnership) {
        let prefs = try createAndLockPreferences()
        defer { SCPreferencesUnlock(prefs) }

        guard let setID = currentSetID(in: prefs) else {
            throw NetworkConfigError.currentSetUnavailable
        }

        let uuid = UUID().uuidString.uppercased()
        let servicePath = "/NetworkServices/\(uuid)" as CFString
        let linkPath = "/Sets/\(setID)/Network/Service/\(uuid)" as CFString

        let inheritedProxies = LoopbackProxyFilter.filterLoopbackProxies(readGlobalProxies())
        var dnsDict: [String: Any] = [:]
        let resolvedDNS = dnsPolicy.resolvedAddresses
        if !resolvedDNS.isEmpty {
            dnsDict["ServerAddresses"] = resolvedDNS
        }

        let ipv6Method = disableIPv6 ? "Off" : "Automatic"
        let serviceDict: [String: Any] = [
            "UserDefinedName": Self.serviceDisplayName,
            "Interface": [
                "DeviceName": hostIf,
                "Hardware": "Ethernet",
                "Type": "Ethernet",
                "UserDefinedName": Self.serviceDisplayName,
            ],
            "IPv4": [
                "ConfigMethod": "DHCP",
            ],
            "IPv6": [
                "ConfigMethod": ipv6Method,
            ],
            "DNS": dnsDict,
            "Proxies": inheritedProxies,
        ]

        guard SCPreferencesPathSetValue(prefs, servicePath, serviceDict as CFDictionary),
              SCPreferencesPathSetLink(prefs, linkPath, servicePath)
        else {
            throw NetworkConfigError.preferencesCommitFailed("Failed to write service triplet")
        }

        var order = readServiceOrder(in: prefs, setID: setID)
        order.removeAll { $0 == uuid }
        order.insert(uuid, at: 0)

        guard writeServiceOrder(order, in: prefs, setID: setID),
              SCPreferencesCommitChanges(prefs),
              SCPreferencesApplyChanges(prefs)
        else {
            throw NetworkConfigError.preferencesCommitFailed("Failed to commit/apply SCPreferences")
        }

        SCPreferencesSynchronize(prefs)
        return (setID, .ownedVirtualService(uuid: uuid, hostIf: hostIf, bpfIf: bpfIf))
    }

    /// Borrows an existing system service created for a native CDC-NCM/ECM `enX` interface.
    /// NEVER creates or deletes the system service entity.
    public func borrowNativeService(
        bsdName: String,
        dnsPolicy: DNSPolicy,
        disableIPv6: Bool = false
    ) throws -> (setID: String, ownership: ServiceOwnership) {
        let prefs = try createAndLockPreferences()
        defer { SCPreferencesUnlock(prefs) }

        guard let setID = currentSetID(in: prefs) else {
            throw NetworkConfigError.currentSetUnavailable
        }

        guard let allServices = SCPreferencesPathGetValue(prefs, "/NetworkServices" as CFString) as? [String: [String: Any]],
              let matched = allServices.first(where: { _, value in
                  guard let iface = value["Interface"] as? [String: Any] else { return false }
                  return (iface["DeviceName"] as? String) == bsdName
              })
        else {
            throw NetworkConfigError.nativeServiceNotFound(bsdName)
        }

        let uuid = matched.key
        let serviceDict = matched.value
        var order = readServiceOrder(in: prefs, setID: setID)
        let previousOrderIndex = order.firstIndex(of: uuid) ?? order.count

        let previousDNS = (serviceDict["DNS"] as? [String: Any])?["ServerAddresses"] as? [String]
        let previousIPv6: [String: String]?

        // Update DNS per policy.
        let dnsPath = "/NetworkServices/\(uuid)/DNS" as CFString
        let resolvedDNS = dnsPolicy.resolvedAddresses
        if resolvedDNS.isEmpty {
            SCPreferencesPathRemoveValue(prefs, dnsPath)
        } else {
            SCPreferencesPathSetValue(prefs, dnsPath, ["ServerAddresses": resolvedDNS] as CFDictionary)
        }

        // Only disable IPv6 while borrowed when IPv6 protection is enabled or an active TUN is detected.
        if disableIPv6 {
            previousIPv6 = stringDictionary(from: serviceDict["IPv6"] as? [String: Any]) ?? ["ConfigMethod": "Automatic"]
            let ipv6Path = "/NetworkServices/\(uuid)/IPv6" as CFString
            SCPreferencesPathSetValue(prefs, ipv6Path, ["ConfigMethod": "Off"] as CFDictionary)
        } else {
            previousIPv6 = nil
        }

        order.removeAll { $0 == uuid }
        order.insert(uuid, at: 0)

        guard writeServiceOrder(order, in: prefs, setID: setID),
              SCPreferencesCommitChanges(prefs),
              SCPreferencesApplyChanges(prefs)
        else {
            throw NetworkConfigError.preferencesCommitFailed("Failed to apply borrowed native service config")
        }

        SCPreferencesSynchronize(prefs)
        let ownership = ServiceOwnership.borrowedNativeService(
            uuid: uuid,
            bsdName: bsdName,
            previousOrderIndex: previousOrderIndex,
            previousDNS: previousDNS,
            previousIPv6: previousIPv6
        )
        return (setID, ownership)
    }

    public func reorderServiceToTop(uuid: String, setID: String? = nil) throws {
        let prefs = try createAndLockPreferences()
        defer { SCPreferencesUnlock(prefs) }

        guard let targetSetID = setID ?? currentSetID(in: prefs) else {
            throw NetworkConfigError.currentSetUnavailable
        }

        var order = readServiceOrder(in: prefs, setID: targetSetID)
        if order.first == uuid {
            return
        }
        order.removeAll { $0 == uuid }
        order.insert(uuid, at: 0)

        guard writeServiceOrder(order, in: prefs, setID: targetSetID),
              SCPreferencesCommitChanges(prefs),
              SCPreferencesApplyChanges(prefs)
        else {
            throw NetworkConfigError.preferencesCommitFailed("Failed to reorder ServiceOrder")
        }
        SCPreferencesSynchronize(prefs)
    }

    /// Cleans up or restores a service across BOTH `registeredSetID` AND current `CurrentSet`.
    public func cleanupService(registeredSetID: String, ownership: ServiceOwnership) throws {
        let prefs = try createAndLockPreferences()
        defer { SCPreferencesUnlock(prefs) }

        let targetSetIDs = Self.cleanupSetIDs(
            registeredSetID: registeredSetID,
            currentSetID: currentSetID(in: prefs)
        )

        switch ownership {
        case .ownedVirtualService(let uuid, _, _):
            for setID in targetSetIDs {
                var order = readServiceOrder(in: prefs, setID: setID)
                if order.contains(uuid) {
                    order.removeAll { $0 == uuid }
                    _ = writeServiceOrder(order, in: prefs, setID: setID)
                }
                let linkPath = "/Sets/\(setID)/Network/Service/\(uuid)" as CFString
                SCPreferencesPathRemoveValue(prefs, linkPath)
            }
            let servicePath = "/NetworkServices/\(uuid)" as CFString
            SCPreferencesPathRemoveValue(prefs, servicePath)

        case .borrowedNativeService(let uuid, _, let previousOrderIndex, let previousDNS, let previousIPv6):
            for setID in targetSetIDs {
                var order = readServiceOrder(in: prefs, setID: setID)
                order.removeAll { $0 == uuid }
                let insertIndex = min(max(previousOrderIndex, 0), order.count)
                order.insert(uuid, at: insertIndex)
                _ = writeServiceOrder(order, in: prefs, setID: setID)
            }
            let dnsPath = "/NetworkServices/\(uuid)/DNS" as CFString
            if let previousDNS, !previousDNS.isEmpty {
                SCPreferencesPathSetValue(prefs, dnsPath, ["ServerAddresses": previousDNS] as CFDictionary)
            } else {
                SCPreferencesPathRemoveValue(prefs, dnsPath)
            }

            if let previousIPv6, !previousIPv6.isEmpty {
                let ipv6Path = "/NetworkServices/\(uuid)/IPv6" as CFString
                SCPreferencesPathSetValue(prefs, ipv6Path, previousIPv6 as CFDictionary)
            }
        }

        _ = SCPreferencesCommitChanges(prefs)
        _ = SCPreferencesApplyChanges(prefs)
        SCPreferencesSynchronize(prefs)
    }

    /// Triggers a native `configd` DHCP renegotiation via SCPreferences touch (never `ipconfig set`).
    public func nudgeServiceDHCP(serviceUUID: String) {
        guard let prefs = try? createAndLockPreferences() else { return }
        defer { SCPreferencesUnlock(prefs) }
        let path = "/NetworkServices/\(serviceUUID)/IPv4" as CFString
        SCPreferencesPathSetValue(prefs, path, ["ConfigMethod": "DHCP"] as CFDictionary)
        _ = SCPreferencesCommitChanges(prefs)
        _ = SCPreferencesApplyChanges(prefs)
        SCPreferencesSynchronize(prefs)
    }

    /// Waits for `configd` native DHCP completion on `State:/Network/Service/<UUID>/IPv4` (up to 15s for cold USB tethering handshake).
    public func waitForDHCP(
        serviceUUID: String,
        interfaceName: String,
        timeoutSeconds: TimeInterval = NetworkConfigManager.defaultDHCPTimeoutSeconds
    ) async throws -> DHCPState {
        let start = Date()
        let deadline = start.addingTimeInterval(timeoutSeconds)
        let nudgeAfter = min(timeoutSeconds * 0.7, 10.0)
        var didNudge = false

        while Date() < deadline {
            if let state = readDHCPState(serviceUUID: serviceUUID) {
                return state
            }
            if !didNudge && Date().timeIntervalSince(start) >= nudgeAfter {
                didNudge = true
                nudgeServiceDHCP(serviceUUID: serviceUUID)
            }
            try await Task.sleep(for: .milliseconds(250))
        }

        throw NetworkConfigError.dhcpTimedOut(uuid: serviceUUID, interface: interfaceName)
    }

    // MARK: - Private Helpers

    private func createAndLockPreferences() throws -> SCPreferences {
        guard let prefs = SCPreferencesCreate(nil, preferencesName as CFString, nil) else {
            throw NetworkConfigError.preferencesCreateFailed
        }
        guard SCPreferencesLock(prefs, true) else {
            throw NetworkConfigError.preferencesLockFailed
        }
        return prefs
    }

    private func currentSetID(in prefs: SCPreferences) -> String? {
        guard let currentSet = SCPreferencesGetValue(prefs, kSCPrefCurrentSet) as? String else {
            return nil
        }
        let prefix = "/Sets/"
        guard currentSet.hasPrefix(prefix) else {
            return currentSet
        }
        return String(currentSet.dropFirst(prefix.count))
    }

    private func readServiceOrder(in prefs: SCPreferences, setID: String) -> [String] {
        let ipv4GlobalPath = "/Sets/\(setID)/Network/Global/IPv4" as CFString
        guard let globalDict = SCPreferencesPathGetValue(prefs, ipv4GlobalPath) as? [String: Any],
              let order = globalDict["ServiceOrder"] as? [String]
        else {
            return []
        }
        return order
    }

    private func writeServiceOrder(_ order: [String], in prefs: SCPreferences, setID: String) -> Bool {
        let ipv4GlobalPath = "/Sets/\(setID)/Network/Global/IPv4" as CFString
        var globalDict = (SCPreferencesPathGetValue(prefs, ipv4GlobalPath) as? [String: Any]) ?? [:]
        globalDict["ServiceOrder"] = order
        return SCPreferencesPathSetValue(prefs, ipv4GlobalPath, globalDict as CFDictionary)
    }

    private func stringDictionary(from dict: [String: Any]?) -> [String: String]? {
        guard let dict else { return nil }
        var result: [String: String] = [:]
        for (key, value) in dict {
            if let stringVal = value as? String {
                result[key] = stringVal
            }
        }
        return result.isEmpty ? nil : result
    }
}
