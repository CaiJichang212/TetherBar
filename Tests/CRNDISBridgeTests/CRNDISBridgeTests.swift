import CRNDISBridge
import Darwin
import Foundation
import Testing

private func putLE32(_ buf: inout [UInt8], offset: Int, value: UInt32) {
    buf[offset + 0] = UInt8(value & 0xFF)
    buf[offset + 1] = UInt8((value >> 8) & 0xFF)
    buf[offset + 2] = UInt8((value >> 16) & 0xFF)
    buf[offset + 3] = UInt8((value >> 24) & 0xFF)
}

private func getLE32(_ buf: [UInt8], offset: Int) -> UInt32 {
    UInt32(buf[offset + 0])
        | (UInt32(buf[offset + 1]) << 8)
        | (UInt32(buf[offset + 2]) << 16)
        | (UInt32(buf[offset + 3]) << 24)
}

private func makeRNDISPacket(
    payload: [UInt8],
    dataOffset: UInt32 = 36,
    trailingPadding: Int = 0
) -> [UInt8] {
    let headerPrefix = Int(8 + dataOffset)
    let msgLen = headerPrefix + payload.count + trailingPadding
    var pkt = [UInt8](repeating: 0, count: msgLen)
    putLE32(&pkt, offset: 0, value: 0x0000_0001) // REMOTE_NDIS_PACKET_MSG
    putLE32(&pkt, offset: 4, value: UInt32(msgLen))
    putLE32(&pkt, offset: 8, value: dataOffset)
    putLE32(&pkt, offset: 12, value: UInt32(payload.count))
    for (i, b) in payload.enumerated() {
        pkt[headerPrefix + i] = b
    }
    return pkt
}

private final class FrameCollector {
    var frames: [[UInt8]] = []
}

private func collectFrame(_ ptr: UnsafePointer<UInt8>?, _ len: Int, _ ctx: UnsafeMutableRawPointer?) {
    guard let ptr, let ctx else { return }
    let collector = Unmanaged<FrameCollector>.fromOpaque(ctx).takeUnretainedValue()
    collector.frames.append(Array(UnsafeBufferPointer(start: ptr, count: len)))
}

private func makeBPFRecord(payload: [UInt8], wordAlign: Int = 4) -> [UInt8] {
    let hdrSize = MemoryLayout<bpf_hdr>.size
    let rawLen = hdrSize + payload.count
    let alignedLen = (rawLen + (wordAlign - 1)) & ~(wordAlign - 1)
    var buf = [UInt8](repeating: 0, count: alignedLen)
    var hdr = bpf_hdr()
    hdr.bh_caplen = UInt32(payload.count)
    hdr.bh_datalen = UInt32(payload.count)
    hdr.bh_hdrlen = UInt16(hdrSize)
    withUnsafeBytes(of: hdr) { raw in
        for i in 0..<hdrSize {
            buf[i] = raw[i]
        }
    }
    for (i, b) in payload.enumerated() {
        buf[hdrSize + i] = b
    }
    return buf
}

@Suite("CRNDISBridge Unit Tests")
struct CRNDISBridgeTests {
    @Test("if_fake_request ABI is exactly 160 bytes (0xa0)")
    func ifFakeRequestSize() {
        #expect(rndis_if_fake_request_size() == 0xa0)
    }

    @Test("rndis_validate_host_mac checks unicast and non-zero")
    func validateHostMac() {
        let valid: [UInt8] = [0x02, 0x11, 0x22, 0x33, 0x44, 0x55]
        let validLocal: [UInt8] = [0x02, 0x00, 0x00, 0x00, 0x00, 0x01]
        let zero: [UInt8] = [0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        let multicast: [UInt8] = [0x01, 0x00, 0x5E, 0x00, 0x00, 0x01]
        let broadcast: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]

        #expect(rndis_validate_host_mac(valid) == 1)
        #expect(rndis_validate_host_mac(validLocal) == 1)
        #expect(rndis_validate_host_mac(zero) == 0)
        #expect(rndis_validate_host_mac(multicast) == 0)
        #expect(rndis_validate_host_mac(broadcast) == 0)
    }

    @Test("rndis_unpack_packets handles single, multi-packet, padding, and zero-tail")
    func unpackValidPackets() {
        let f1 = Array<UInt8>(repeating: 0xAA, count: 60)
        let f2 = Array<UInt8>(repeating: 0xBB, count: 14)
        let f3 = Array<UInt8>(repeating: 0xCC, count: 1518)

        let p1 = makeRNDISPacket(payload: f1, dataOffset: 36, trailingPadding: 4)
        let p2 = makeRNDISPacket(payload: f2, dataOffset: 40, trailingPadding: 2)
        let p3 = makeRNDISPacket(payload: f3, dataOffset: 36, trailingPadding: 0)
        let zeroTail = [UInt8](repeating: 0, count: 64)

        let combined = p1 + p2 + p3 + zeroTail
        let collector = FrameCollector()
        var drops: UInt64 = 0

        let count = combined.withUnsafeBufferPointer { buf in
            rndis_unpack_packets(
                buf.baseAddress,
                buf.count,
                collectFrame,
                Unmanaged.passUnretained(collector).toOpaque(),
                &drops
            )
        }

        #expect(count == 3)
        #expect(drops == 0)
        #expect(collector.frames.count == 3)
        #expect(collector.frames[0] == f1)
        #expect(collector.frames[1] == f2)
        #expect(collector.frames[2] == f3)
    }

    @Test("rndis_unpack_packets drops out-of-range frames and stops on malformed/overflow headers")
    func unpackMalformedPackets() {
        let tooShort = makeRNDISPacket(payload: [UInt8](repeating: 0x11, count: 13))
        let valid = makeRNDISPacket(payload: [UInt8](repeating: 0x22, count: 64))
        let tooLong = makeRNDISPacket(payload: [UInt8](repeating: 0x33, count: 1519))

        var drops: UInt64 = 0
        let collector = FrameCollector()
        let combined = tooShort + valid + tooLong
        let count = combined.withUnsafeBufferPointer { buf in
            rndis_unpack_packets(
                buf.baseAddress,
                buf.count,
                collectFrame,
                Unmanaged.passUnretained(collector).toOpaque(),
                &drops
            )
        }
        #expect(count == 1)
        #expect(drops == 2)
        #expect(collector.frames == [[UInt8](repeating: 0x22, count: 64)])

        // Overflowing data_offset / msg_len
        var bad = [UInt8](repeating: 0, count: 64)
        putLE32(&bad, offset: 0, value: 0x0000_0001)
        putLE32(&bad, offset: 4, value: 64)
        putLE32(&bad, offset: 8, value: 0xFFFF_FFF0) // overflow
        putLE32(&bad, offset: 12, value: 20)
        drops = 0
        let badCollector = FrameCollector()
        let badCount = bad.withUnsafeBufferPointer { buf in
            rndis_unpack_packets(
                buf.baseAddress,
                buf.count,
                collectFrame,
                Unmanaged.passUnretained(badCollector).toOpaque(),
                &drops
            )
        }
        #expect(badCount == 0)
        #expect(drops == 1)
        #expect(badCollector.frames.isEmpty)

        // msg_len exceeds buffer length
        var trunc = makeRNDISPacket(payload: [UInt8](repeating: 0x44, count: 64))
        putLE32(&trunc, offset: 4, value: UInt32(trunc.count + 16))
        drops = 0
        let truncCount = trunc.withUnsafeBufferPointer { buf in
            rndis_unpack_packets(buf.baseAddress, buf.count, nil, nil, &drops)
        }
        #expect(truncCount == 0)
        #expect(drops == 1)
    }

    @Test("rndis_pack_packet sets DataOffset=36 and enforces TX limits")
    func packPacket() {
        let frame = Array<UInt8>(repeating: 0x5A, count: 60)
        var out = [UInt8](repeating: 0, count: 1600)
        var outLen = 0

        let rc = frame.withUnsafeBufferPointer { inBuf in
            out.withUnsafeMutableBufferPointer { outBuf in
                rndis_pack_packet(
                    inBuf.baseAddress,
                    inBuf.count,
                    1580,
                    outBuf.baseAddress,
                    outBuf.count,
                    &outLen
                )
            }
        }
        #expect(rc == RNDIS_OK.rawValue)
        #expect(outLen == 44 + 60)
        #expect(getLE32(out, offset: 0) == 0x0000_0001)
        #expect(getLE32(out, offset: 4) == UInt32(44 + 60))
        #expect(getLE32(out, offset: 8) == 36)
        #expect(getLE32(out, offset: 12) == 60)
        #expect(Array(out[44..<(44 + 60)]) == frame)

        // Reject exceeding dev_max_transfer_size
        let rcDevMax = frame.withUnsafeBufferPointer { inBuf in
            out.withUnsafeMutableBufferPointer { outBuf in
                rndis_pack_packet(
                    inBuf.baseAddress,
                    inBuf.count,
                    100, // 44 + 60 = 104 > 100
                    outBuf.baseAddress,
                    outBuf.count,
                    &outLen
                )
            }
        }
        #expect(rcDevMax == RNDIS_ERR_INVALID_ARG.rawValue)

        // Reject out_cap too small
        var tiny = [UInt8](repeating: 0, count: 80)
        let rcTiny = frame.withUnsafeBufferPointer { inBuf in
            tiny.withUnsafeMutableBufferPointer { outBuf in
                rndis_pack_packet(
                    inBuf.baseAddress,
                    inBuf.count,
                    1580,
                    outBuf.baseAddress,
                    outBuf.count,
                    &outLen
                )
            }
        }
        #expect(rcTiny == RNDIS_ERR_INVALID_ARG.rawValue)
    }

    @Test("rndis_parse_bpf_chunk handles BPF_WORDALIGN, multiple frames, and truncated header")
    func parseBPFChunk() {
        let f1 = Array<UInt8>(repeating: 0x01, count: 15) // unaligned length
        let f2 = Array<UInt8>(repeating: 0x02, count: 60)
        let f3 = Array<UInt8>(repeating: 0x03, count: 17) // unaligned length

        let chunk = makeBPFRecord(payload: f1) + makeBPFRecord(payload: f2) + makeBPFRecord(payload: f3)
        let collector = FrameCollector()
        let count = chunk.withUnsafeBufferPointer { buf in
            rndis_parse_bpf_chunk(
                buf.baseAddress,
                buf.count,
                collectFrame,
                Unmanaged.passUnretained(collector).toOpaque()
            )
        }
        #expect(count == 3)
        #expect(collector.frames == [f1, f2, f3])

        // Truncated header
        let shortHdr = [UInt8](repeating: 0, count: 8)
        let shortCollector = FrameCollector()
        let shortCount = shortHdr.withUnsafeBufferPointer { buf in
            rndis_parse_bpf_chunk(
                buf.baseAddress,
                buf.count,
                collectFrame,
                Unmanaged.passUnretained(shortCollector).toOpaque()
            )
        }
        #expect(shortCount == 0)
        #expect(shortCollector.frames.isEmpty)

        // Truncated payload
        let truncatedPayload = Array(makeBPFRecord(payload: f2).dropLast(10))
        let tpCollector = FrameCollector()
        let tpCount = truncatedPayload.withUnsafeBufferPointer { buf in
            rndis_parse_bpf_chunk(
                buf.baseAddress,
                buf.count,
                collectFrame,
                Unmanaged.passUnretained(tpCollector).toOpaque()
            )
        }
        #expect(tpCount == 0)
        #expect(tpCollector.frames.isEmpty)
    }

    @Test("rndis_parse_bpf_chunk handles XNU DLT_EN10MB bh_hdrlen=18 (smaller than sizeof(bpf_hdr)=20)")
    func parseBPFChunkRealXNUHeaderLen() {
        func makeXNURecord(payload: [UInt8]) -> [UInt8] {
            let hdrLen = 18 // XNU SIZEOF_BPF_HDR for DLT_EN10MB
            #expect(hdrLen < MemoryLayout<bpf_hdr>.size)
            let rawLen = hdrLen + payload.count
            let alignedLen = (rawLen + 3) & ~3
            var buf = [UInt8](repeating: 0, count: alignedLen)
            var hdr = bpf_hdr()
            hdr.bh_caplen = UInt32(payload.count)
            hdr.bh_datalen = UInt32(payload.count)
            hdr.bh_hdrlen = UInt16(hdrLen)
            withUnsafeBytes(of: hdr) { raw in
                for i in 0..<hdrLen {
                    buf[i] = raw[i]
                }
            }
            for (i, b) in payload.enumerated() {
                buf[hdrLen + i] = b
            }
            return buf
        }

        let f1 = Array<UInt8>(repeating: 0xDE, count: 42) // ARP-like
        let f2 = Array<UInt8>(repeating: 0xAD, count: 342) // DHCP-like
        let chunk = makeXNURecord(payload: f1) + makeXNURecord(payload: f2)

        let collector = FrameCollector()
        let count = chunk.withUnsafeBufferPointer { buf in
            rndis_parse_bpf_chunk(
                buf.baseAddress,
                buf.count,
                collectFrame,
                Unmanaged.passUnretained(collector).toOpaque()
            )
        }
        #expect(count == 2)
        #expect(collector.frames == [f1, f2])
    }

    @Test("USB CDC-NCM/ECM dock exclusion skips Apple and wired NICs unless Android companion is present")
    func usbDockExclusion() {
        // Excluded dock / wired Ethernet / Apple VIDs without Android companion
        #expect(rndis_usb_should_exclude_ncm_ecm(0x05AC, 0) == 1) // Apple
        #expect(rndis_usb_should_exclude_ncm_ecm(0x0BDA, 0) == 1) // Realtek
        #expect(rndis_usb_should_exclude_ncm_ecm(0x0B95, 0) == 1) // ASIX
        #expect(rndis_usb_should_exclude_ncm_ecm(0x2188, 0) == 1) // CalDigit
        #expect(rndis_usb_should_exclude_ncm_ecm(0x8086, 0) == 1) // Intel

        // Allowed if Android companion interface (ADB or MTP) is co-present, except Apple (0x05AC) which is always excluded
        #expect(rndis_usb_should_exclude_ncm_ecm(0x0BDA, 1) == 0)
        #expect(rndis_usb_should_exclude_ncm_ecm(0x05AC, 1) == 1)

        // General Android OEM VIDs are never excluded
        #expect(rndis_usb_should_exclude_ncm_ecm(0x18D1, 0) == 0) // Google
        #expect(rndis_usb_should_exclude_ncm_ecm(0x04E8, 0) == 0) // Samsung
        #expect(rndis_usb_should_exclude_ncm_ecm(0x2717, 0) == 0) // Xiaomi
        #expect(rndis_usb_should_exclude_ncm_ecm(0x22D9, 0) == 0) // OPPO/OnePlus
    }

    @Test("rndis_lookup_utun_owner rejects non-utun and malformed interface names")
    func lookupUtunOwnerValidation() {
        var pid: Int32 = -1
        var procBuf = [CChar](repeating: 0, count: 64)
        var pathBuf = [CChar](repeating: 0, count: 256)

        for invalid in ["en0", "utun", "utunabc", "utun-1", ""] {
            let rc = invalid.withCString { ifPtr in
                rndis_lookup_utun_owner(ifPtr, &pid, &procBuf, procBuf.count, &pathBuf, pathBuf.count)
            }
            #expect(rc == RNDIS_ERR_INVALID_ARG.rawValue)
            #expect(pid == 0)
        }
    }
}
