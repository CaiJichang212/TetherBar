import CRNDISBridge
import Darwin
import Foundation

private nonisolated(unsafe) var gStopRequested: sig_atomic_t = 0

private func handleSignal(_ sig: Int32) {
    gStopRequested = 1
}

private func cString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        let bytes = raw.bindMemory(to: UInt8.self)
        let nulIndex = bytes.firstIndex(of: 0) ?? bytes.endIndex
        return String(decoding: bytes[..<nulIndex], as: UTF8.self)
    }
}

private func formatMAC(_ mac: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)) -> String {
    String(
        format: "%02x:%02x:%02x:%02x:%02x:%02x",
        mac.0, mac.1, mac.2, mac.3, mac.4, mac.5
    )
}

private func runScan() -> Int32 {
    let maxCount = 32
    var list = [rndis_usb_candidate_t](repeating: rndis_usb_candidate_t(), count: maxCount)
    var count = 0

    let rc = list.withUnsafeMutableBufferPointer { buf in
        rndis_scan_candidates(buf.baseAddress, maxCount, &count)
    }
    guard rc == RNDIS_OK.rawValue else {
        fputs("rndis_scan_candidates failed: \(rc)\n", stderr)
        return 1
    }

    print("Found \(count) USB network candidate(s):")
    for i in 0..<count {
        let c = list[i]
        let product = cString(c.product)
        let serial = cString(c.serial)
        let mode: String
        if c.is_native_ncm_ecm != 0 {
            mode = "CDC-NCM/ECM"
        } else if c.ctrl_interface >= 0 {
            mode = "RNDIS"
        } else {
            mode = "ADB-only"
        }
        let drv = c.kernel_driver_active != 0 ? "kernel-driver-active" : "unclaimed"
        let line = String(
            format: "  [%d] %@ VID=0x%04x PID=0x%04x loc=0x%08x bus=%u addr=%u ctrl=%d data=%d alt=%d intr=0x%02x in=0x%02x out=0x%02x mps=%u (%@) product=%@ serial=%@",
            i, mode, c.vid, c.pid, c.location_id, c.bus_number, c.device_address,
            c.ctrl_interface, c.data_interface, c.data_altsetting,
            c.ep_intr_in, c.ep_bulk_in, c.ep_bulk_out, c.bulk_out_max_packet,
            drv, product, serial
        )
        print(line)
    }
    return 0
}

private func runBridge() -> Int32 {
    var list = [rndis_usb_candidate_t](repeating: rndis_usb_candidate_t(), count: 32)
    var count = 0
    let scanRC = list.withUnsafeMutableBufferPointer { buf in
        rndis_scan_candidates(buf.baseAddress, 32, &count)
    }
    guard scanRC == RNDIS_OK.rawValue else {
        fputs("rndis_scan_candidates failed: \(scanRC)\n", stderr)
        return 1
    }

    guard let target = list.prefix(count).first(where: { $0.is_native_ncm_ecm == 0 && $0.ctrl_interface >= 0 }) else {
        fputs("No RNDIS candidate found.\n", stderr)
        return 1
    }

    signal(SIGINT, handleSignal)
    signal(SIGTERM, handleSignal)

    var targetCopy = target
    var bridge: OpaquePointer?
    var info = rndis_bridge_info_t()

    let startRC = rndis_bridge_start(
        &targetCopy,
        { code, reason, _ in
            let msg = reason.map { String(cString: $0) } ?? "unknown"
            fputs("[FATAL] bridge error \(code): \(msg)\n", stderr)
            gStopRequested = 1
        },
        nil,
        &bridge,
        &info
    )
    guard startRC == RNDIS_OK.rawValue, let activeBridge = bridge else {
        fputs("rndis_bridge_start failed: \(startRC)\n", stderr)
        return 1
    }

    print(
        "Bridge started: host_if=\(cString(info.host_if)) bpf_if=\(cString(info.bpf_if)) " +
        "host_mac=\(formatMAC(info.host_mac)) dev_max_xfer=\(info.dev_max_transfer_size) " +
        "max_pkts=\(info.max_packets_per_transfer)"
    )
    print("Press Ctrl-C to stop...")

    var lastStats = rndis_bridge_stats_t()
    var elapsedSeconds = 0
    while gStopRequested == 0 {
        sleep(1)
        elapsedSeconds += 1
        var stats = rndis_bridge_stats_t()
        rndis_bridge_read_stats(activeBridge, &stats)
        let rxDelta = stats.rx_bytes &- lastStats.rx_bytes
        let txDelta = stats.tx_bytes &- lastStats.tx_bytes
        print(
            "[\(elapsedSeconds)s] stats: rx=\(rxDelta) B/s (\(stats.rx_packets) pkts) " +
            "tx=\(txDelta) B/s (\(stats.tx_packets) pkts) drops=\(stats.drops)"
        )
        fflush(stdout)
        lastStats = stats
    }

    print("\nStopping bridge...")
    let stopRC = rndis_bridge_stop(activeBridge, 0)
    print("Bridge stopped (rc=\(stopRC)).")
    return stopRC == RNDIS_OK.rawValue ? 0 : 1
}

let args = CommandLine.arguments.dropFirst()
if args.contains("--scan") || args.isEmpty {
    exit(runScan())
} else if args.contains("--run") {
    if args.contains("--debug") {
        setenv("RNDIS_BRIDGE_DEBUG", "1", 1)
    }
    exit(runBridge())
} else {
    fputs("Usage: RNDISBridgeCLI [--scan | --run [--debug]]\n", stderr)
    exit(2)
}
