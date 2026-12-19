import Foundation
import Testing
@testable import SharedIPC

@Suite("SharedIPC Codable and Framing Tests")
struct SharedIPCTests {
    private let fixedDate = Date(timeIntervalSince1970: 1_734_567_890)

    @Test("AppConfig and DNSPolicy roundtrip")
    func appConfigRoundtrip() throws {
        let configs: [AppConfig] = [
            .default,
            AppConfig(
                enabled: false,
                keepHighestPriority: false,
                dnsPolicy: .custom(["1.1.1.1", "8.8.8.8"]),
                enablePFIPv6Protection: false,
                enableADBAutoTrigger: true,
                customADBPath: "/opt/homebrew/bin/adb",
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
        #expect(DNSPolicy.publicDefault.resolvedAddresses == ["223.5.5.5", "119.29.29.29"])
        #expect(DNSPolicy.custom(["9.9.9.9"]).resolvedAddresses == ["9.9.9.9"])
        #expect(DNSPolicy.dhcp.resolvedAddresses.isEmpty)

        for config in configs {
            let frame = try IPCFraming.encodeFrame(config)
            var buffer = IPCFrameBuffer()
            buffer.append(frame)
            let payload = try #require(try buffer.nextFrame())
            let decoded = try IPCFraming.decodePayload(AppConfig.self, from: payload)
            #expect(decoded == config)
        }
    }

    @Test("ConnectionSnapshot roundtrip across phases")
    func connectionSnapshotRoundtrip() throws {
        let snapshot = ConnectionSnapshot(
            phase: .connected,
            deviceName: "OPPO Find X9 Pro",
            usbSerial: "ABCD1234",
            locationID: 0x0012_3400,
            protocolMode: .rndis,
            interfaceName: "feth10",
            ipv4Address: "192.168.188.42",
            gatewayAddress: "192.168.188.1",
            dnsServers: ["223.5.5.5", "119.29.29.29"],
            primaryInterface: "feth10",
            pfAnchorStatus: .active,
            flClashTUNActive: true,
            lastErrorMessage: nil,
            updatedAt: fixedDate
        )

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
            directProbe: ProbeResult(name: "USB Direct", reachable: true, latencyMs: 18.5, detail: "223.5.5.5:443"),
            stackProbe: ProbeResult(name: "System Stack", reachable: true, latencyMs: 42.0, detail: "HTTP 204"),
            flClashTUNActive: true,
            primaryInterface: "feth10",
            pfAnchorStatus: .active,
            warnings: [warning],
            generatedAt: fixedDate
        )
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
            .adbTriggerRequested(usbSerial: "OPPO123", locationID: 0x0102_0304),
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
