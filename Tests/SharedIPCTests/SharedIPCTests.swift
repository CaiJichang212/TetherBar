import Foundation
import Testing
@testable import SharedIPC

@Suite("SharedIPC Codable and Framing Tests")
struct SharedIPCTests {
    private let fixedDate = Date(timeIntervalSince1970: 1_734_567_890)

    @Test("AppConfig, DNSPolicy presets, locale default, and legacy decoding")
    func appConfigRoundtrip() throws {
        let configs: [AppConfig] = [
            .default,
            AppConfig(
                enabled: true,
                keepHighestPriority: true,
                dnsPolicy: .publicGlobal,
                enablePFIPv6Protection: true,
                enableADBAutoTrigger: false,
                customADBPath: nil,
                showSpeedInMenuBar: false
            ),
            AppConfig(
                enabled: true,
                keepHighestPriority: true,
                dnsPolicy: .publicChina,
                enablePFIPv6Protection: true,
                enableADBAutoTrigger: false,
                customADBPath: nil,
                showSpeedInMenuBar: false
            ),
            AppConfig(
                enabled: false,
                keepHighestPriority: false,
                dnsPolicy: .custom(["1.1.1.1", "8.8.8.8"]),
                enablePFIPv6Protection: false,
                enableADBAutoTrigger: true,
                customADBPath: "/usr/local/bin/adb",
                showSpeedInMenuBar: false
            ),
            AppConfig(
                enabled: true,
                keepHighestPriority: true,
                dnsPolicy: .dhcp,
                enablePFIPv6Protection: true,
                enableADBAutoTrigger: false,
                customADBPath: nil,
                showSpeedInMenuBar: true
            ),
        ]

        #expect(AppConfig.default.showSpeedInMenuBar == false)
        #expect(IPCConstants.socketPath == "/var/run/android-usb-mac.sock")
        #expect(IPCConstants.pfAnchorName == "com.apple/com.androidusbmac")
        #expect(DNSPolicy.publicGlobal.resolvedAddresses == ["1.1.1.1", "8.8.8.8"])
        #expect(DNSPolicy.publicChina.resolvedAddresses == ["223.5.5.5", "119.29.29.29"])
        #expect(DNSPolicy.custom(["9.9.9.9"]).resolvedAddresses == ["9.9.9.9"])
        #expect(DNSPolicy.dhcp.resolvedAddresses.isEmpty)
        #expect(DNSPolicy.localeDefault(locale: Locale(identifier: "zh_CN")) == .publicChina)
        #expect(DNSPolicy.localeDefault(locale: Locale(identifier: "en_US")) == .publicGlobal)
        #expect(DNSPolicy.localeDefault(locale: Locale(identifier: "ja_JP")) == .publicGlobal)

        for config in configs {
            let frame = try IPCFraming.encodeFrame(config)
            var buffer = IPCFrameBuffer()
            buffer.append(frame)
            let payload = try #require(try buffer.nextFrame())
            let decoded = try IPCFraming.decodePayload(AppConfig.self, from: payload)
            #expect(decoded == config)
        }

        // Legacy "publicDefault" payloads decode cleanly to .publicChina
        let legacyKeyedJSON = Data(#"{"publicDefault":{}}"#.utf8)
        #expect(try IPCFraming.decodePayload(DNSPolicy.self, from: legacyKeyedJSON) == .publicChina)

        let legacyStringJSON = Data(#""publicDefault""#.utf8)
        #expect(try IPCFraming.decodePayload(DNSPolicy.self, from: legacyStringJSON) == .publicChina)
    }

    @Test("TUNInterfaceInfo displayLabel and ConnectionSnapshot roundtrip")
    func connectionSnapshotRoundtrip() throws {
        let namedTUN = TUNInterfaceInfo(interfaceName: "utun4", ownerName: "Clash Verge", ipv4Address: "198.18.0.1")
        let unnamedTUN = TUNInterfaceInfo(interfaceName: "utun5", ownerName: nil, ipv4Address: "100.64.0.1")
        let blankOwnerTUN = TUNInterfaceInfo(interfaceName: "utun6", ownerName: "   ")

        #expect(namedTUN.displayLabel == "Clash Verge (utun4)")
        #expect(unnamedTUN.displayLabel == "utun5")
        #expect(blankOwnerTUN.displayLabel == "utun6")

        let snapshot = ConnectionSnapshot(
            phase: .connected,
            deviceName: "Android Phone",
            usbSerial: "ABCD1234",
            locationID: 0x0012_3400,
            protocolMode: .rndis,
            interfaceName: "feth10",
            ipv4Address: "192.168.188.42",
            gatewayAddress: "192.168.188.1",
            dnsServers: DNSPolicy.globalPublicServers,
            primaryInterface: "feth10",
            pfAnchorStatus: .active,
            activeTUNInterfaces: [namedTUN, unnamedTUN],
            lastErrorMessage: nil,
            updatedAt: fixedDate
        )

        #expect(snapshot.hasActiveTUN == true)
        #expect(snapshot.primaryTUNInterface == namedTUN)
        #expect(ConnectionSnapshot.idle.hasActiveTUN == false)
        #expect(ConnectionSnapshot.idle.primaryTUNInterface == nil)

        let frame = try IPCFraming.encodeFrame(snapshot)
        var buffer = IPCFrameBuffer()
        buffer.append(frame)
        let payload = try #require(try buffer.nextFrame())
        let decoded = try IPCFraming.decodePayload(ConnectionSnapshot.self, from: payload)
        #expect(decoded == snapshot)
    }

    @Test("All IPCCommand cases roundtrip inside IPCCommandEnvelope")
    func allIPCCommandsRoundtrip() throws {
        let outcomes: [ADBTriggerOutcome] = [
            .succeeded,
            .blockedFallbackSettings,
            .unauthorized,
            .adbMissing,
            .timedOut,
            .failed("SecurityException: MANAGE_USB"),
        ]

        var commands: [IPCCommand] = [
            .setEnabled(true),
            .setEnabled(false),
            .updateConfig(.default),
            .runDiagnostics,
            .resetNetworkState,
            .requestSnapshot,
        ]
        commands.append(contentsOf: outcomes.map { .adbTriggerCompleted($0) })

        for command in commands {
            let envelope = IPCCommandEnvelope(requestID: UUID(), command: command)
            let frame = try IPCFraming.encodeFrame(envelope)
            var buffer = IPCFrameBuffer()
            buffer.append(frame)
            let payload = try #require(try buffer.nextFrame())
            let decoded = try IPCFraming.decodePayload(IPCCommandEnvelope.self, from: payload)
            #expect(decoded == envelope)
        }
    }

    @Test("All IPCEvent cases roundtrip inside IPCEventEnvelope")
    func allIPCEventsRoundtrip() throws {
        let requestID = UUID()
        let warning = DiagnosticWarning(
            id: UUID(),
            kind: .subnetOverlap,
            message: "检测到网段重叠",
            suggestion: "请在手机端重新开启 USB 网络共享",
            timestamp: fixedDate
        )
        let report = DiagnosticsReport(
            directProbe: ProbeResult(name: "USB Direct", reachable: true, latencyMs: 18.5, detail: "1.1.1.1:443"),
            stackProbe: ProbeResult(name: "System Stack", reachable: true, latencyMs: 42.0, detail: "HTTP 204"),
            activeTUNInterfaces: [
                TUNInterfaceInfo(interfaceName: "utun4", ownerName: "WireGuard", ipv4Address: "10.0.0.2"),
            ],
            primaryInterface: "feth10",
            pfAnchorStatus: .active,
            warnings: [warning],
            generatedAt: fixedDate
        )
        #expect(report.hasActiveTUN == true)
        let emptyReport = DiagnosticsReport(
            directProbe: report.directProbe,
            stackProbe: report.stackProbe
        )
        #expect(emptyReport.hasActiveTUN == false)
        let metrics = TrafficMetrics(
            rxBytesPerSecond: 12_345_678,
            txBytesPerSecond: 2_345_678,
            totalRxBytes: 987_654_321,
            totalTxBytes: 123_456_789,
            rxPackets: 100_000,
            txPackets: 45_000,
            drops: 2,
            timestamp: fixedDate
        )

        let events: [IPCEvent] = [
            .stateChanged(.idle),
            .adbTriggerRequested(usbSerial: "ANDROID123", locationID: 0x0102_0304),
            .metricsUpdated(metrics),
            .warningRaised(warning),
            .diagnosticsCompleted(report),
            .commandAck(requestID: requestID, ok: true, errorMessage: nil),
            .commandAck(requestID: requestID, ok: false, errorMessage: "failed"),
        ]

        for event in events {
            let envelope = IPCEventEnvelope(event: event)
            let frame = try IPCFraming.encodeFrame(envelope)
            var buffer = IPCFrameBuffer()
            buffer.append(frame)
            let payload = try #require(try buffer.nextFrame())
            let decoded = try IPCFraming.decodePayload(IPCEventEnvelope.self, from: payload)
            #expect(decoded == envelope)
        }
    }

    @Test("Fragmented and concatenated multi-frame buffering")
    func fragmentedAndMultiFrameBuffer() throws {
        let env1 = IPCCommandEnvelope(command: .setEnabled(true))
        let env2 = IPCCommandEnvelope(command: .runDiagnostics)
        let env3 = IPCCommandEnvelope(command: .resetNetworkState)

        let combined = try IPCFraming.encodeFrame(env1)
            + IPCFraming.encodeFrame(env2)
            + IPCFraming.encodeFrame(env3)

        var buffer = IPCFrameBuffer()
        var decoded: [IPCCommandEnvelope] = []

        // Feed byte-by-byte to exercise header and payload fragmentation
        for byte in combined {
            buffer.append(Data([byte]))
            for payload in try buffer.drainFrames() {
                decoded.append(try IPCFraming.decodePayload(IPCCommandEnvelope.self, from: payload))
            }
        }

        #expect(buffer.bufferedByteCount == 0)
        #expect(decoded == [env1, env2, env3])
    }

    @Test("Oversized and zero-length frames are rejected")
    func oversizedAndZeroLengthFrames() throws {
        // Zero-length wrap rejection
        #expect(throws: IPCFramingError.invalidFrameLength(0)) {
            _ = try IPCFraming.wrapPayload(Data())
        }

        // Oversized wrap rejection
        let oversized = Data(repeating: 0x41, count: IPCFraming.maxFrameSize + 1)
        #expect(throws: IPCFramingError.payloadTooLarge(IPCFraming.maxFrameSize + 1)) {
            _ = try IPCFraming.wrapPayload(oversized)
        }

        // Oversized header in buffer
        var buffer = IPCFrameBuffer()
        var oversizedHeader = UInt32(IPCFraming.maxFrameSize + 1).bigEndian
        let headerData = withUnsafeBytes(of: &oversizedHeader) { Data($0) }
        buffer.append(headerData)
        #expect(throws: IPCFramingError.payloadTooLarge(IPCFraming.maxFrameSize + 1)) {
            _ = try buffer.nextFrame()
        }
        #expect(buffer.bufferedByteCount == 0)

        // Zero-length header in buffer
        buffer.append(Data([0, 0, 0, 0]))
        #expect(throws: IPCFramingError.invalidFrameLength(0)) {
            _ = try buffer.nextFrame()
        }
        #expect(buffer.bufferedByteCount == 0)
    }
}
