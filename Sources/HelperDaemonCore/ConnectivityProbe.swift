import Darwin
import Foundation
import SharedIPC

public enum ConnectivityProbe {
    public static let directProbeTargets: [(host: String, port: UInt16)] = [
        ("223.5.5.5", 443),
        ("119.29.29.29", 443),
    ]

    public static let primaryStackProbeURL = "http://connectivitycheck.platform.hicloud.com/generate_204"
    public static let fallbackStackProbeURL = "https://www.qualcomm.cn/generate_204"
    public static let overseasReferenceURL = "https://www.gstatic.com/generate_204"

    // MARK: - Pure Testable Diagnostic Classifier

    public static func classifyProbeOutcome(
        directReachable: Bool,
        stackReachable: Bool,
        en0Active: Bool,
        flClashTUNActive: Bool,
        isFirstAttempt: Bool
    ) -> DiagnosticWarning? {
        if directReachable && !stackReachable {
            if isFirstAttempt && en0Active && flClashTUNActive {
                return DiagnosticWarning(
                    kind: .staleProxyConnections,
                    message: "USB 5G 已就绪，存量代理连接仍在切换",
                    suggestion: "可在 FlClash 点击「关闭连接」立即生效，或等待 30–60 秒自动重连"
                )
            }
            return DiagnosticWarning(
                kind: .probeIssue,
                message: "USB 5G 通道正常，但系统默认网络栈暂不可达",
                suggestion: flClashTUNActive
                    ? "请检查 Mac 端 FlClash 节点或 DNS 设置"
                    : "请检查 DNS 配置或尝试重置网络状态"
            )
        }

        if !directReachable && !stackReachable {
            return DiagnosticWarning(
                kind: .probeIssue,
                message: "USB 5G 底层链路与系统默认栈均不可达",
                suggestion: "请确认手机 5G 移动数据正常开启且未处于无服务状态"
            )
        }

        if !directReachable && stackReachable {
            return DiagnosticWarning(
                kind: .probeIssue,
                message: "系统网络可达，但 USB 5G 直连探针失败",
                suggestion: "当前流量可能仍在走其他网卡或代理隧道，请检查 ServiceOrder 优先级"
            )
        }

        return nil
    }

    // MARK: - Accurate FlClash TUN Detection (avoids utun0-utun3 false positives)

    public static func isFlClashTUNActive() -> Bool {
        let activeUtuns = activeUtunInterfacesWithIPv4()
        guard !activeUtuns.isEmpty else {
            return false
        }
        return hasPublicSplitRoute(onInterfaceNames: Set(activeUtuns))
    }

    public static func isInterfaceActive(_ name: String) -> Bool {
        let interfaces = NetworkConfigManager.readActiveIPv4Interfaces()
        return interfaces.contains { $0.name == name && $0.isUp && $0.isRunning }
    }

    private static func activeUtunInterfacesWithIPv4() -> [String] {
        let interfaces = NetworkConfigManager.readActiveIPv4Interfaces()
        return interfaces.compactMap { info in
            guard info.name.hasPrefix("utun"),
                  info.isUp,
                  info.isRunning,
                  info.address != 0
            else {
                return nil
            }
            return info.name
        }
    }

    private static func hasPublicSplitRoute(onInterfaceNames utunNames: Set<String>) -> Bool {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP2, 0]
        var bufferSize: size_t = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &bufferSize, nil, 0) == 0, bufferSize > 0 else {
            return false
        }

        var buffer = [UInt8](repeating: 0, count: bufferSize)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &bufferSize, nil, 0) == 0 else {
            return false
        }

        var offset = 0
        let total = bufferSize
        while offset + MemoryLayout<rt_msghdr2>.size <= total {
            let msgLen: Int = buffer.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return 0 }
                let hdr = base.advanced(by: offset).assumingMemoryBound(to: rt_msghdr2.self).pointee
                return Int(hdr.rtm_msglen)
            }
            guard msgLen > 0, offset + msgLen <= total else {
                break
            }

            let matched = buffer.withUnsafeBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return false }
                let hdrPtr = base.advanced(by: offset).assumingMemoryBound(to: rt_msghdr2.self)
                let hdr = hdrPtr.pointee
                let ifIndex = UInt32(hdr.rtm_index)
                guard ifIndex != 0 else { return false }

                var ifNameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(ifIndex, &ifNameBuf) != nil else { return false }
                let ifName = ifNameBuf.withUnsafeBufferPointer { ptr -> String in
                    guard let ptrBase = ptr.baseAddress else { return "" }
                    let len = strnlen(ptrBase, ptr.count)
                    return String(decoding: UnsafeRawBufferPointer(start: ptrBase, count: len), as: UTF8.self)
                }
                guard utunNames.contains(ifName) else { return false }

                // Parse RTA_DST and compressed XNU RTA_NETMASK sockaddrs after rt_msghdr2.
                let msgEnd = offset + msgLen
                var saOffset = offset + MemoryLayout<rt_msghdr2>.size
                var dstIP: UInt32?
                var netmask: UInt32?

                for bit in 0..<8 {
                    let flag = Int32(1 << bit)
                    guard (hdr.rtm_addrs & flag) != 0 else { continue }
                    guard saOffset + 2 <= msgEnd else { break }
                    let saLen = Int(raw[saOffset])
                    let saFamily = raw[saOffset + 1]
                    let alignedLen = saLen > 0 ? ((saLen + 3) & ~3) : MemoryLayout<UInt32>.size

                    if flag == RTAX_DST_BIT {
                        if saFamily == UInt8(AF_INET), saLen >= 8, saOffset + 8 <= msgEnd {
                            dstIP = (UInt32(raw[saOffset + 4]) << 24)
                                | (UInt32(raw[saOffset + 5]) << 16)
                                | (UInt32(raw[saOffset + 6]) << 8)
                                | UInt32(raw[saOffset + 7])
                        }
                    } else if flag == RTAX_NETMASK_BIT {
                        let sliceEnd = min(saOffset + max(saLen, 1), msgEnd)
                        let slice = UnsafeBufferPointer(
                            start: raw.baseAddress?.advanced(by: saOffset).assumingMemoryBound(to: UInt8.self),
                            count: sliceEnd - saOffset
                        )
                        netmask = decodeBSDNetmask(from: slice)
                    }
                    saOffset += alignedLen
                }

                guard let dst = dstIP, let mask = netmask else { return false }
                return isPublicSplitRoute(destination: dst, netmask: mask)
            }

            if matched {
                return true
            }
            offset += msgLen
        }
        return false
    }

    private static let RTAX_DST_BIT: Int32 = 1 << 0
    private static let RTAX_NETMASK_BIT: Int32 = 1 << 2

    /// Decodes a BSD/XNU compressed `RTA_NETMASK` sockaddr (where `sa_len` may be 5..8 and
    /// `sa_family` is commonly 255 or 0, with trailing zero octets omitted).
    public static func decodeBSDNetmask(from saBytes: UnsafeBufferPointer<UInt8>) -> UInt32 {
        guard !saBytes.isEmpty else { return 0 }
        let saLen = Int(saBytes[0])
        guard saLen > 4 else { return 0 }
        let available = min(saLen - 4, 4, max(saBytes.count - 4, 0))
        var result: UInt32 = 0
        for i in 0..<available {
            result |= UInt32(saBytes[4 + i]) << UInt32(24 - i * 8)
        }
        return result
    }

    public static func decodeBSDNetmask(from bytes: [UInt8]) -> UInt32 {
        bytes.withUnsafeBufferPointer { decodeBSDNetmask(from: $0) }
    }

    public static func isPublicSplitRoute(destination: UInt32, netmask: UInt32) -> Bool {
        // Common Mihomo / FlClash TUN split routes: 0.0.0.0/1, 128.0.0.0/1, 1.0.0.0/8, 2.0.0.0/7, etc.
        if (destination == 0x0000_0000 && netmask == 0x8000_0000) ||
            (destination == 0x8000_0000 && netmask == 0x8000_0000) ||
            (destination == 0x0100_0000 && netmask == 0xFF00_0000)
        {
            return true
        }
        // Generic check: a non-host route covering public space outside RFC1918 / loopback / link-local.
        let prefixBits = netmask.nonzeroBitCount
        guard prefixBits >= 1 && prefixBits <= 16 else { return false }
        let firstOctet = (destination >> 24) & 0xFF
        return firstOctet == 1 || firstOctet == 2 || firstOctet == 4 || firstOctet == 8 || firstOctet == 128
    }

    // MARK: - Probes

    /// Direct probe bound to the USB interface index using ONLY IPv4 literals (ZERO DNS lookup).
    public static func runUSBDirectProbe(
        interfaceName: String?,
        gatewayIP: String?,
        timeoutSeconds: Double = 2.0
    ) -> ProbeResult {
        guard let interfaceName, !interfaceName.isEmpty else {
            return ProbeResult(name: "USB Direct Probe", reachable: false, detail: "未绑定 USB 接口")
        }
        let ifIndex = if_nametoindex(interfaceName)
        guard ifIndex != 0 else {
            return ProbeResult(name: "USB Direct Probe", reachable: false, detail: "接口 \(interfaceName) 不存在")
        }

        var targets = directProbeTargets
        if let gatewayIP, !gatewayIP.isEmpty {
            targets.insert((gatewayIP, 53), at: 0)
        }

        var failures: [String] = []
        for target in targets {
            let start = Date()
            if tcpConnectBound(ipLiteral: target.host, port: target.port, ifIndex: ifIndex, timeoutSeconds: timeoutSeconds) {
                let elapsedMs = Date().timeIntervalSince(start) * 1000.0
                return ProbeResult(
                    name: "USB Direct Probe",
                    reachable: true,
                    latencyMs: elapsedMs,
                    detail: "\(interfaceName) -> \(target.host):\(target.port)"
                )
            } else {
                failures.append("\(target.host):\(target.port)")
            }
        }

        return ProbeResult(
            name: "USB Direct Probe",
            reachable: false,
            detail: "失败目标: \(failures.joined(separator: ", "))"
        )
    }

    /// System stack probe using normal DNS + HTTP/HTTPS.
    public static func runSystemStackProbe(flClashTUNActive: Bool) async -> ProbeResult {
        let primary = await httpProbe(urlString: primaryStackProbeURL)
        if primary.reachable {
            var detail = primary.detail ?? "HTTP 204 OK"
            if flClashTUNActive {
                let overseas = await httpProbe(urlString: overseasReferenceURL)
                detail += overseas.reachable ? "（海外参考可达）" : "（海外参考不可达）"
            }
            return ProbeResult(
                name: "System Stack Probe",
                reachable: true,
                latencyMs: primary.latencyMs,
                detail: detail
            )
        }

        let fallback = await httpProbe(urlString: fallbackStackProbeURL)
        return ProbeResult(
            name: "System Stack Probe",
            reachable: fallback.reachable,
            latencyMs: fallback.latencyMs,
            detail: fallback.reachable
                ? (fallback.detail ?? "备用端点可达")
                : "主备端点均失败 (\(primary.detail ?? "err") / \(fallback.detail ?? "err"))"
        )
    }

    public static func runFullDiagnostics(
        interfaceName: String?,
        gatewayIP: String?,
        primaryInterface: String?,
        pfAnchorStatus: PFAnchorStatus,
        isFirstAttempt: Bool = false
    ) async -> DiagnosticsReport {
        let flClashActive = isFlClashTUNActive()
        let en0Active = isInterfaceActive("en0")
        let direct = runUSBDirectProbe(interfaceName: interfaceName, gatewayIP: gatewayIP)
        let stack = await runSystemStackProbe(flClashTUNActive: flClashActive)

        var warnings: [DiagnosticWarning] = []
        if let hint = classifyProbeOutcome(
            directReachable: direct.reachable,
            stackReachable: stack.reachable,
            en0Active: en0Active,
            flClashTUNActive: flClashActive,
            isFirstAttempt: isFirstAttempt
        ) {
            warnings.append(hint)
        }

        return DiagnosticsReport(
            directProbe: direct,
            stackProbe: stack,
            flClashTUNActive: flClashActive,
            primaryInterface: primaryInterface,
            pfAnchorStatus: pfAnchorStatus,
            warnings: warnings
        )
    }

    private static func tcpConnectBound(
        ipLiteral: String,
        port: UInt16,
        ifIndex: UInt32,
        timeoutSeconds: Double
    ) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ipLiteral, &addr.sin_addr) == 1 else {
            return false
        }

        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var boundIndex = ifIndex
        guard setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &boundIndex, socklen_t(MemoryLayout<UInt32>.size)) == 0 else {
            return false
        }

        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return false
        }

        let connectRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connectRC == 0 {
            return true
        }
        guard errno == EINPROGRESS else {
            return false
        }

        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let timeoutMs = Int32(max(timeoutSeconds * 1000.0, 100.0))
        let pollRC = Darwin.poll(&pfd, 1, timeoutMs)
        guard pollRC > 0 else {
            return false
        }

        var soError: Int32 = 0
        var soLen = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &soLen) == 0 else {
            return false
        }
        return soError == 0
    }

    private static func httpProbe(urlString: String) async -> ProbeResult {
        guard let url = URL(string: urlString) else {
            return ProbeResult(name: "HTTP Probe", reachable: false, detail: "无效 URL")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3.0
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let start = Date()
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let elapsedMs = Date().timeIntervalSince(start) * 1000.0
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let ok = (200...399).contains(statusCode)
            return ProbeResult(
                name: "HTTP Probe",
                reachable: ok,
                latencyMs: elapsedMs,
                detail: "HTTP \(statusCode)"
            )
        } catch {
            return ProbeResult(name: "HTTP Probe", reachable: false, detail: error.localizedDescription)
        }
    }
}
