import Foundation
import HelperDaemonCore
import SharedIPC
import Testing

private final class MockCommandRunner: CommandRunning, @unchecked Sendable {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
        let stdinString: String?
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private let handler: (String, [String], Data?) -> CommandOutput

    init(handler: @escaping (String, [String], Data?) -> CommandOutput) {
        self.handler = handler
    }

    var calls: [Call] {
        lock.lock()
        defer { lock.unlock() }
        return _calls
    }

    func run(executable: String, arguments: [String], stdinData: Data?) -> CommandOutput {
        lock.lock()
        _calls.append(
            Call(
                executable: executable,
                arguments: arguments,
                stdinString: stdinData.flatMap { String(data: $0, encoding: .utf8) }
            )
        )
        lock.unlock()
        return handler(executable, arguments, stdinData)
    }
}

@Suite("Cooldown & State Machine Tests")
struct CooldownAndStateMachineTests {
    @Test("15s cooldown blocks immediate re-trigger and expires cleanly")
    func cooldownWindow() {
        var tracker = CooldownTracker(cooldownSeconds: 15.0)
        let key = DeviceKey(serial: "ANDROID-1234", locationID: 0x0110_0000)
        let otherKey = DeviceKey(serial: "ANDROID-5678", locationID: 0x0120_0000)
        let t0 = Date(timeIntervalSince1970: 1_000)

        #expect(!tracker.isInCooldown(for: key, at: t0))

        tracker.recordDisconnect(for: key, at: t0)
        #expect(tracker.isInCooldown(for: key, at: t0.addingTimeInterval(0)))
        #expect(tracker.isInCooldown(for: key, at: t0.addingTimeInterval(14.9)))
        #expect(!tracker.isInCooldown(for: key, at: t0.addingTimeInterval(15.0)))
        #expect(!tracker.isInCooldown(for: otherKey, at: t0.addingTimeInterval(1.0)))
    }

    @Test("State machine transition contract")
    func stateTransitions() {
        #expect(StateMachineRules.isValidTransition(from: .idle, to: .deviceDetected))
        #expect(StateMachineRules.isValidTransition(from: .deviceDetected, to: .adbTriggering))
        #expect(StateMachineRules.isValidTransition(from: .deviceDetected, to: .waitingUserToggle))
        #expect(StateMachineRules.isValidTransition(from: .deviceDetected, to: .negotiatingLink))
        #expect(StateMachineRules.isValidTransition(from: .adbTriggering, to: .waitingUserToggle))
        #expect(StateMachineRules.isValidTransition(from: .negotiatingLink, to: .configuringNetwork))
        #expect(StateMachineRules.isValidTransition(from: .configuringNetwork, to: .connected))
        #expect(StateMachineRules.isValidTransition(from: .connected, to: .disconnecting))
        #expect(StateMachineRules.isValidTransition(from: .disconnecting, to: .idle))
        #expect(StateMachineRules.isValidTransition(from: .error, to: .idle))

        #expect(!StateMachineRules.isValidTransition(from: .idle, to: .connected))
        #expect(!StateMachineRules.isValidTransition(from: .connected, to: .adbTriggering))
        #expect(!StateMachineRules.isValidTransition(from: .disconnecting, to: .connected))
    }

    @Test("Vendor-agnostic candidate selection prioritizes tethering-ready devices over ADB-only devices")
    func candidatePriority() {
        let twoTethering: [(vid: UInt16, hasTethering: Bool)] = [
            (vid: 0x18D1, hasTethering: true),
            (vid: 0x22D9, hasTethering: true),
        ]
        #expect(StateMachineRules.selectPreferredCandidateIndex(from: twoTethering) == 0)

        let adbThenTethering: [(vid: UInt16, hasTethering: Bool)] = [
            (vid: 0x04E8, hasTethering: false),
            (vid: 0x18D1, hasTethering: true),
        ]
        #expect(StateMachineRules.selectPreferredCandidateIndex(from: adbThenTethering) == 1)

        let adbOnly: [(vid: UInt16, hasTethering: Bool)] = [
            (vid: 0x2717, hasTethering: false),
        ]
        #expect(StateMachineRules.selectPreferredCandidateIndex(from: adbOnly) == 0)
        #expect(StateMachineRules.selectPreferredCandidateIndex(from: []) == nil)
    }

    @Test("System power response contract never allows power change on wake messages")
    func powerContract() {
        #expect(SystemPowerContract.action(for: SystemPowerContract.messageCanSystemSleep) == .allowPowerChangeImmediately)
        #expect(SystemPowerContract.action(for: SystemPowerContract.messageSystemWillSleep) == .teardownThenAllowPowerChange)
        #expect(SystemPowerContract.action(for: SystemPowerContract.messageSystemHasPoweredOn) == .scheduleBusRescan(delaySeconds: 0.5))
        #expect(SystemPowerContract.action(for: SystemPowerContract.messageSystemWillPowerOn) == .ignore)
        #expect(SystemPowerContract.action(for: SystemPowerContract.messageSystemWillNotSleep) == .ignore)
    }
}

@Suite("Network Config Helper Tests")
struct NetworkConfigHelperTests {
    @Test("Generic prefix subnet overlap detection")
    func subnetOverlap() throws {
        let feth = IPv4InterfaceInfo(
            name: "feth10",
            address: try #require(IPv4InterfaceInfo.parseIPv4("192.168.42.10")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.255.0"))
        )
        let en0SameSubnet = IPv4InterfaceInfo(
            name: "en0",
            address: try #require(IPv4InterfaceInfo.parseIPv4("192.168.42.88")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.255.0"))
        )
        let en0BroaderMaskOverlap = IPv4InterfaceInfo(
            name: "en0",
            address: try #require(IPv4InterfaceInfo.parseIPv4("192.168.43.1")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.0.0"))
        )
        let en0Disjoint = IPv4InterfaceInfo(
            name: "en0",
            address: try #require(IPv4InterfaceInfo.parseIPv4("10.0.1.5")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.255.0"))
        )
        let loopback = IPv4InterfaceInfo(
            name: "lo0",
            address: try #require(IPv4InterfaceInfo.parseIPv4("192.168.42.1")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.255.0")),
            isLoopback: true
        )

        #expect(NetworkConfigManager.subnetsOverlap(feth, en0SameSubnet))
        #expect(NetworkConfigManager.subnetsOverlap(feth, en0BroaderMaskOverlap))
        #expect(!NetworkConfigManager.subnetsOverlap(feth, en0Disjoint))

        let overlaps = NetworkConfigManager.findOverlappingInterfaces(
            targetName: "feth10",
            interfaces: [feth, en0SameSubnet, en0Disjoint, loopback]
        )
        #expect(overlaps.map(\.name) == ["en0"])
    }

    @Test("Priority drift circuit breaker trips at 3 triggers inside 30s window")
    func priorityDriftBreaker() {
        var breaker = PriorityDriftBreaker(windowSeconds: 30.0, maxTriggers: 3)
        let t0 = Date(timeIntervalSince1970: 5_000)

        let r1 = breaker.recordReorder(at: t0)
        #expect(!r1)
        let r2 = breaker.recordReorder(at: t0.addingTimeInterval(10))
        #expect(!r2)
        let r3 = breaker.recordReorder(at: t0.addingTimeInterval(25))
        #expect(r3)
        #expect(breaker.isPaused)

        breaker.reset()
        #expect(!breaker.isPaused)
        let r4 = breaker.recordReorder(at: t0)
        #expect(!r4)
        let r5 = breaker.recordReorder(at: t0.addingTimeInterval(20))
        #expect(!r5)
        // First timestamp expired (>30s ago) before third event.
        let r6 = breaker.recordReorder(at: t0.addingTimeInterval(35))
        #expect(!r6)
    }

    @Test("pfctl -E Token parsing and mock anchor lifecycle never invokes pfctl -d")
    func pfTokenAndMockLifecycle() {
        let stderrSample = """
        No ALTQ support in kernel
        ALTQ related functions disabled
        pf enabled
        Token : 1234567890123456789
        """
        #expect(NetworkConfigManager.parsePFToken(from: stderrSample) == "1234567890123456789")
        #expect(NetworkConfigManager.parsePFToken(from: "pf already enabled") == nil)

        let mock = MockCommandRunner { executable, arguments, _ in
            if executable == "/sbin/pfctl", arguments.contains("-E") {
                return CommandOutput(exitCode: 0, stdout: "", stderr: "Token : 424242\n")
            }
            return CommandOutput(exitCode: 0, stdout: "", stderr: "")
        }

        let manager = NetworkConfigManager(commandRunner: mock)
        let enableResult = manager.enablePFAnchor()
        #expect(enableResult == .success("424242"))

        manager.teardownPFAnchor(token: "424242")

        let calls = mock.calls
        #expect(calls.count == 3)
        #expect(calls[0].arguments == ["-E", "-a", "com.apple/com.androidusbmac", "-f", "-"])
        #expect(calls[0].stdinString?.contains("block return out quick inet6 from any to { 2000::/3, 64:ff9b::/96 }") == true)
        #expect(calls[1].arguments == ["-a", "com.apple/com.androidusbmac", "-F", "all"])
        #expect(calls[2].arguments == ["-X", "424242"])
        #expect(calls.allSatisfy { !$0.arguments.contains("-d") })
    }

    @Test("Loopback proxy inheritance filter keeps localhost proxies and drops remote ones")
    func loopbackProxyFilter() {
        let loopbackProxies: [String: String] = [
            "HTTPEnable": "1",
            "HTTPProxy": "127.0.0.1",
            "HTTPPort": "7890",
            "HTTPSEnable": "1",
            "HTTPSProxy": "localhost",
            "HTTPSPort": "7890",
            "SOCKSEnable": "1",
            "SOCKSProxy": "10.0.0.2",
            "SOCKSPort": "1080",
            "ExcludeSimpleHostnames": "1",
        ]
        let filtered = LoopbackProxyFilter.filterLoopbackProxyStrings(loopbackProxies)
        #expect(filtered["HTTPEnable"] == "1")
        #expect(filtered["HTTPProxy"] == "127.0.0.1")
        #expect(filtered["HTTPPort"] == "7890")
        #expect(filtered["HTTPSProxy"] == "localhost")
        #expect(filtered["SOCKSProxy"] == nil)
        #expect(filtered["ExcludeSimpleHostnames"] == "1")

        let remoteOnly: [String: String] = [
            "HTTPEnable": "1",
            "HTTPProxy": "192.168.1.10",
            "HTTPPort": "8080",
        ]
        #expect(LoopbackProxyFilter.filterLoopbackProxyStrings(remoteOnly).isEmpty)
    }

    @Test("Dual-set cleanup IDs deduplicate matching registered and current sets")
    func cleanupSetIDsDedup() {
        #expect(
            NetworkConfigManager.cleanupSetIDs(registeredSetID: "SET-A", currentSetID: "SET-A")
                == ["SET-A"]
        )
        #expect(
            NetworkConfigManager.cleanupSetIDs(registeredSetID: "SET-A", currentSetID: "SET-B")
                == ["SET-A", "SET-B"]
        )
        #expect(
            NetworkConfigManager.cleanupSetIDs(registeredSetID: "SET-A", currentSetID: nil)
                == ["SET-A"]
        )
    }
}

@Suite("StateStore Persistence Tests")
struct StateStoreTests {
    @Test("Atomic save, reload, overwrite, and clear for owned and borrowed services")
    func ownedAndBorrowedPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("android-usb-mac-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeURL = tempDir.appendingPathComponent("state.json")
        let store = StateStore(fileURL: storeURL)

        #expect(try store.load() == nil)

        let owned = HelperPersistedState(
            registeredSetID: "SET-1111",
            serviceOwnership: .ownedVirtualService(uuid: "SVC-2222", hostIf: "feth10", bpfIf: "feth11"),
            originalFakeSysctls: FakeSysctlSnapshot(
                hwcsum: 1,
                bsdMode: 0,
                nxattach: 1,
                tsoSupport: 1,
                fcs: 0,
                trailerLength: 0
            ),
            pfToken: "998877",
            protocolMode: .rndis
        )
        try store.save(owned)
        #expect(try store.load() == owned)

        let attrs = try FileManager.default.attributesOfItem(atPath: storeURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        // Legacy FakeSysctlSnapshot JSON without presentMask still decodes cleanly.
        let legacyJSON = """
        {"hwcsum":1,"bsdMode":0,"nxattach":1,"tsoSupport":1,"fcs":0,"trailerLength":0}
        """
        let decodedLegacy = try JSONDecoder().decode(FakeSysctlSnapshot.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.presentMask == 0x3F)

        let borrowed = HelperPersistedState(
            registeredSetID: "SET-1111",
            serviceOwnership: .borrowedNativeService(
                uuid: "SYS-NCM-1",
                bsdName: "en5",
                previousOrderIndex: 3,
                previousDNS: ["192.168.1.1"],
                previousIPv6: ["ConfigMethod": "Automatic"]
            ),
            originalFakeSysctls: nil,
            pfToken: "112233",
            protocolMode: .cdcNcm
        )
        try store.save(borrowed)
        #expect(try store.load() == borrowed)

        try store.clear()
        #expect(try store.load() == nil)
    }
}

@Suite("ConnectivityProbe Classifier Tests")
struct ConnectivityProbeTests {
    @Test("Diagnostic hint classification covers stale proxy, generic TUN DNS, and healthy paths")
    func hintClassification() {
        let sampleTUN = [TUNInterfaceInfo(interfaceName: "utun4", ownerName: "Surge", ipv4Address: "198.18.0.1")]

        #expect(
            ConnectivityProbe.classifyProbeOutcome(
                directReachable: true,
                stackReachable: true,
                hasOtherActiveInterface: true,
                activeTUNInterfaces: sampleTUN,
                isFirstAttempt: true
            ) == nil
        )

        let stale = ConnectivityProbe.classifyProbeOutcome(
            directReachable: true,
            stackReachable: false,
            hasOtherActiveInterface: true,
            activeTUNInterfaces: sampleTUN,
            isFirstAttempt: true
        )
        #expect(stale?.kind == .staleProxyConnections)
        #expect(stale?.suggestion?.contains("Surge (utun4)") == true)
        #expect(stale?.suggestion?.contains("FlClash") == false)

        let persistentTUN = ConnectivityProbe.classifyProbeOutcome(
            directReachable: true,
            stackReachable: false,
            hasOtherActiveInterface: true,
            activeTUNInterfaces: sampleTUN,
            isFirstAttempt: false
        )
        #expect(persistentTUN?.kind == .probeIssue)
        #expect(persistentTUN?.suggestion?.contains("VPN / 代理") == true)
        #expect(persistentTUN?.suggestion?.contains("FlClash") == false)

        let bothDown = ConnectivityProbe.classifyProbeOutcome(
            directReachable: false,
            stackReachable: false,
            hasOtherActiveInterface: false,
            activeTUNInterfaces: [],
            isFirstAttempt: false
        )
        #expect(bothDown?.kind == .probeIssue)
        #expect(bothDown?.suggestion?.contains("USB 网络共享") == true)
    }

    @Test("Tunnel traffic route detection matches 0.0.0.0/0 default route and public split routes while ignoring private subnets")
    func tunnelTrafficRouteDetection() {
        #expect(ConnectivityProbe.isTunnelTrafficRoute(destination: 0x0000_0000, netmask: 0x0000_0000)) // 0.0.0.0/0
        #expect(ConnectivityProbe.isTunnelTrafficRoute(destination: 0x0000_0000, netmask: 0x8000_0000)) // 0.0.0.0/1
        #expect(ConnectivityProbe.isTunnelTrafficRoute(destination: 0x8000_0000, netmask: 0x8000_0000)) // 128.0.0.0/1
        #expect(ConnectivityProbe.isTunnelTrafficRoute(destination: 0x0100_0000, netmask: 0xFF00_0000)) // 1.0.0.0/8
        #expect(!ConnectivityProbe.isTunnelTrafficRoute(destination: 0xC0A8_0000, netmask: 0xFFFF_0000)) // 192.168.0.0/16
        #expect(!ConnectivityProbe.isTunnelTrafficRoute(destination: 0x0A00_0000, netmask: 0xFF00_0000)) // 10.0.0.0/8
    }

    @Test("Compressed XNU RTA_NETMASK sockaddrs decode accurately")
    func decodeCompressedXNUnetmask() {
        let maskSlash8 = ConnectivityProbe.decodeBSDNetmask(from: [5, 255, 255, 255, 255])
        let maskSlash7 = ConnectivityProbe.decodeBSDNetmask(from: [5, 255, 255, 255, 254])
        let maskSlash16 = ConnectivityProbe.decodeBSDNetmask(from: [6, 0, 0, 0, 255, 255])
        let maskZero = ConnectivityProbe.decodeBSDNetmask(from: [0, 0, 0, 0])

        #expect(maskSlash8 == 0xFF00_0000)
        #expect(maskSlash7 == 0xFE00_0000)
        #expect(maskSlash16 == 0xFFFF_0000)
        #expect(maskZero == 0)
        #expect(ConnectivityProbe.isTunnelTrafficRoute(destination: 0x0100_0000, netmask: maskSlash8))
        #expect(ConnectivityProbe.isTunnelTrafficRoute(destination: 0x0200_0000, netmask: maskSlash7))
        #expect(ConnectivityProbe.isTunnelTrafficRoute(destination: 0x0000_0000, netmask: maskZero))
    }

    @Test("Owner display name extraction resolves .app bundles and CLI daemons generically")
    func ownerDisplayNameExtraction() {
        #expect(
            ConnectivityProbe.extractOwnerDisplayName(
                execPath: "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo",
                procName: "verge-mihomo"
            ) == "Clash Verge"
        )
        #expect(
            ConnectivityProbe.extractOwnerDisplayName(
                execPath: "/usr/local/bin/sing-box",
                procName: "sing-box"
            ) == "sing-box"
        )
        #expect(
            ConnectivityProbe.extractOwnerDisplayName(
                execPath: "/opt/bin/tailscaled",
                procName: ""
            ) == "tailscaled"
        )
        #expect(
            ConnectivityProbe.extractOwnerDisplayName(execPath: nil, procName: nil) == nil
        )
    }

    @Test("Other active physical interface detection handles non-en0 layouts and ignores virtual interfaces")
    func otherPhysicalInterfaceDetection() throws {
        let feth10 = IPv4InterfaceInfo(
            name: "feth10",
            address: try #require(IPv4InterfaceInfo.parseIPv4("192.168.42.10")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.255.0"))
        )
        let utun4 = IPv4InterfaceInfo(
            name: "utun4",
            address: try #require(IPv4InterfaceInfo.parseIPv4("198.18.0.1")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.0.0"))
        )
        let awdl0 = IPv4InterfaceInfo(
            name: "awdl0",
            address: try #require(IPv4InterfaceInfo.parseIPv4("169.254.1.2")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.0.0"))
        )
        let en1 = IPv4InterfaceInfo(
            name: "en1",
            address: try #require(IPv4InterfaceInfo.parseIPv4("192.168.1.50")),
            netmask: try #require(IPv4InterfaceInfo.parseIPv4("255.255.255.0"))
        )

        #expect(!ConnectivityProbe.hasOtherActivePhysicalInterface(excluding: "feth10", in: [feth10, utun4, awdl0]))
        #expect(ConnectivityProbe.hasOtherActivePhysicalInterface(excluding: "feth10", in: [feth10, utun4, en1]))
        #expect(!ConnectivityProbe.hasOtherActivePhysicalInterface(excluding: "en1", in: [en1, utun4]))
    }
}
