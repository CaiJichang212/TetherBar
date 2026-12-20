import CRNDISBridge
import Darwin
import Foundation
import SharedIPC
import SystemConfiguration

private final class TUNOwnerCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cachedKeys: [(name: String, ipv4: String)] = []
    private var cachedResult: [TUNInterfaceInfo] = []
    private var lastResolvedAt: Date?

    func getIfValid(keys: [(name: String, ipv4: String)], ttl: TimeInterval, now: Date) -> [TUNInterfaceInfo]? {
        lock.lock()
        defer { lock.unlock() }
        guard let lastResolvedAt,
              now.timeIntervalSince(lastResolvedAt) < ttl,
              cachedKeys.count == keys.count,
              zip(cachedKeys, keys).allSatisfy({ $0.name == $1.name && $0.ipv4 == $1.ipv4 })
        else {
            return nil
        }
        return cachedResult
    }

    func store(keys: [(name: String, ipv4: String)], result: [TUNInterfaceInfo], at date: Date) {
        lock.lock()
        cachedKeys = keys
        cachedResult = result
        lastResolvedAt = date
        lock.unlock()
    }

    func invalidate() {
        lock.lock()
        cachedKeys = []
        cachedResult = []
        lastResolvedAt = nil
        lock.unlock()
    }
}

public enum ConnectivityProbe {
    public static let directProbeTargets: [(host: String, port: UInt16)] = [
        ("1.1.1.1", 443),
        ("8.8.8.8", 443),
        ("223.5.5.5", 443),
        ("119.29.29.29", 443),
    ]

    public static let primaryStackProbeURL = "http://captive.apple.com/hotspot-detect.html"
    public static let fallbackStackProbeURLs: [String] = [
        "https://cp.cloudflare.com/generate_204",
        "https://www.gstatic.com/generate_204",
    ]

    private static let tunOwnerCacheTTLSeconds: TimeInterval = 10.0
    private static let tunOwnerCache = TUNOwnerCache()

    private static let nonPhysicalInterfacePrefixes: [String] = [
        "utun",
        "awdl",
        "llw",
        "bridge",
        "lo",
        "anpi",
        "ap",
        "gif",
        "stf",
        "feth",
        "ipsec",
        "ppp",
    ]

    // MARK: - Pure Testable Diagnostic Classifier

    public static func classifyProbeOutcome(
        directReachable: Bool,
        stackReachable: Bool,
        hasOtherActiveInterface: Bool,
        activeTUNInterfaces: [TUNInterfaceInfo],
        isFirstAttempt: Bool
    ) -> DiagnosticWarning? {
        let hasActiveTUN = !activeTUNInterfaces.isEmpty

        if directReachable && !stackReachable {
            if isFirstAttempt && hasOtherActiveInterface && hasActiveTUN {
                let tunLabel = activeTUNInterfaces.first?.displayLabel ?? "TUN"
                return DiagnosticWarning(
                    kind: .staleProxyConnections,
                    message: "USB 网络已就绪，存量代理连接仍在切换",
                    suggestion: "可在 \(tunLabel) 代理/VPN 客户端中关闭存量连接立即生效，或等待 30–60 秒自动重连"
                )
            }
            return DiagnosticWarning(
                kind: .probeIssue,
                message: "USB 网络通道正常，但系统默认网络栈暂不可达",
                suggestion: hasActiveTUN
                    ? "请检查 Mac 端 VPN / 代理客户端节点或 DNS 设置"
                    : "请检查 DNS 配置或尝试重置网络状态"
            )
        }

        if !directReachable && !stackReachable {
            return DiagnosticWarning(
                kind: .probeIssue,
                message: "USB 底层链路与系统默认网络栈均不可达",
                suggestion: "请确认手机移动数据及「USB 网络共享」已开启且处于联网状态"
            )
        }

        if !directReachable && stackReachable {
            return DiagnosticWarning(
                kind: .probeIssue,
                message: "系统网络可达，但 USB 直连探针失败",
                suggestion: "当前流量可能仍在走其他网卡或代理隧道，请检查 ServiceOrder 优先级"
            )
        }

        return nil
    }

    // MARK: - Generic Active TUN Detection & Owner Attribution

    public static func detectActiveTUNInterfaces(forceRefresh: Bool = false) -> [TUNInterfaceInfo] {
        let activeUtunMap = activeUtunInterfacesWithIPv4()
        guard !activeUtunMap.isEmpty else {
            tunOwnerCache.invalidate()
            return []
        }

        var matchedNames = routedUtunInterfaceNames(among: Set(activeUtunMap.keys))
        if let primaryIf = readPrimaryInterfaceName(), activeUtunMap[primaryIf] != nil {
            matchedNames.insert(primaryIf)
        }

        guard !matchedNames.isEmpty else {
            tunOwnerCache.invalidate()
            return []
        }

        let sortedNames = matchedNames.sorted { lhs, rhs in
            let lUnit = utunUnitNumber(lhs)
            let rUnit = utunUnitNumber(rhs)
            if lUnit != rUnit {
                return lUnit < rUnit
            }
            return lhs < rhs
        }

        let cacheKeys = sortedNames.map { name in
            (name: name, ipv4: activeUtunMap[name]?.addressString ?? "")
        }
        let now = Date()
        if !forceRefresh,
           let cached = tunOwnerCache.getIfValid(keys: cacheKeys, ttl: tunOwnerCacheTTLSeconds, now: now)
        {
            return cached
        }

        let scServiceNamesByInterface = readSystemConfigServiceNamesByInterface()
        let resolved: [TUNInterfaceInfo] = sortedNames.map { ifName in
            let ipv4 = activeUtunMap[ifName]?.addressString
            let owner = resolveTUNOwnerName(
                interfaceName: ifName,
                scServiceNamesByInterface: scServiceNamesByInterface
            )
            return TUNInterfaceInfo(interfaceName: ifName, ownerName: owner, ipv4Address: ipv4)
        }

        tunOwnerCache.store(keys: cacheKeys, result: resolved, at: now)
        return resolved
    }

    public static func hasOtherActivePhysicalInterface(
        excluding targetInterface: String?,
        in interfaces: [IPv4InterfaceInfo]
    ) -> Bool {
        interfaces.contains { info in
            guard info.isUp, info.isRunning, !info.isLoopback, info.address != 0 else {
                return false
            }
            if let targetInterface, !targetInterface.isEmpty, info.name == targetInterface {
                return false
            }
            return !nonPhysicalInterfacePrefixes.contains(where: { info.name.hasPrefix($0) })
        }
    }

    public static func hasOtherActivePhysicalInterface(excluding targetInterface: String?) -> Bool {
        let interfaces = NetworkConfigManager.readActiveIPv4Interfaces()
        return hasOtherActivePhysicalInterface(excluding: targetInterface, in: interfaces)
    }

    /// Extracts a human-readable app or process name from an executable path and `proc_name`.
    public static func extractOwnerDisplayName(execPath: String?, procName: String?) -> String? {
        if let execPath, !execPath.isEmpty {
            let url = URL(fileURLWithPath: execPath)
            let components = url.pathComponents
            if let appIdx = components.firstIndex(where: { $0.hasSuffix(".app") && $0.count > 4 }) {
                let bundleComponents = Array(components[0...appIdx])
                let bundlePath = NSString.path(withComponents: bundleComponents)
                if let bundle = Bundle(path: bundlePath) {
                    if let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                        !displayName.isEmpty
                    {
                        return displayName
                    }
                    if let bundleName = (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                        !bundleName.isEmpty
                    {
                        return bundleName
                    }
                }
                let appComponent = components[appIdx]
                let stripped = String(appComponent.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !stripped.isEmpty {
                    return stripped
                }
            }
        }

        if let procName {
            let trimmed = procName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }

        if let execPath, !execPath.isEmpty {
            let base = URL(fileURLWithPath: execPath).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty {
                return base
            }
        }

        return nil
    }

    private static func resolveTUNOwnerName(
        interfaceName: String,
        scServiceNamesByInterface: [String: String]
    ) -> String? {
        // Layer 1: SCDynamicStore / SCPreferences NetworkExtension / VPN service name.
        if let scName = scServiceNamesByInterface[interfaceName]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !scName.isEmpty
        {
            return scName
        }

        // Layer 2: libproc kern_ctl com.apple.net.utun_control owner lookup.
        var pid: Int32 = 0
        var procBuf = [CChar](repeating: 0, count: 256)
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))

        let rc: Int32 = interfaceName.withCString { ifPtr in
            procBuf.withUnsafeMutableBufferPointer { pBuf in
                pathBuf.withUnsafeMutableBufferPointer { eBuf in
                    rndis_lookup_utun_owner(
                        ifPtr,
                        &pid,
                        pBuf.baseAddress,
                        pBuf.count,
                        eBuf.baseAddress,
                        eBuf.count
                    )
                }
            }
        }

        guard rc == RNDIS_OK.rawValue else {
            return nil
        }

        let procName = cStringFromBuffer(procBuf)
        let execPath = cStringFromBuffer(pathBuf)
        return extractOwnerDisplayName(execPath: execPath, procName: procName)
    }

    private static func readPrimaryInterfaceName() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "com.androidusbmac.probe" as CFString, nil, nil),
              let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else {
            return nil
        }
        return dict["PrimaryInterface"] as? String
    }

    private static func readSystemConfigServiceNamesByInterface() -> [String: String] {
        guard let store = SCDynamicStoreCreate(nil, "com.androidusbmac.probe.tun" as CFString, nil, nil),
              let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/.*/IPv4" as CFString) as? [String]
        else {
            return [:]
        }

        var result: [String: String] = [:]
        let prefs = SCPreferencesCreate(nil, "com.androidusbmac.probe.tun" as CFString, nil)

        for key in keys {
            guard let ipv4Dict = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  let ifName = ipv4Dict["InterfaceName"] as? String,
                  ifName.hasPrefix("utun")
            else {
                continue
            }

            let parts = key.split(separator: "/")
            // Expected: ["State:", "Network", "Service", "<UUID>", "IPv4"]
            guard parts.count >= 5 else { continue }
            let uuid = String(parts[3])

            if let setupDict = SCDynamicStoreCopyValue(store, "Setup:/Network/Service/\(uuid)" as CFString) as? [String: Any],
               let name = (setupDict["UserDefinedName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !name.isEmpty
            {
                result[ifName] = name
                continue
            }

            if let prefs,
               let serviceDict = SCPreferencesPathGetValue(prefs, "/NetworkServices/\(uuid)" as CFString) as? [String: Any],
               let name = (serviceDict["UserDefinedName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !name.isEmpty
            {
                result[ifName] = name
            }
        }

        return result
    }

    private static func activeUtunInterfacesWithIPv4() -> [String: IPv4InterfaceInfo] {
        let interfaces = NetworkConfigManager.readActiveIPv4Interfaces()
        var map: [String: IPv4InterfaceInfo] = [:]
        for info in interfaces {
            guard info.name.hasPrefix("utun"),
                  info.isUp,
                  info.isRunning,
                  info.address != 0
            else {
                continue
            }
            if map[info.name] == nil {
                map[info.name] = info
            }
        }
        return map
    }

    private static func utunUnitNumber(_ name: String) -> Int {
        guard name.hasPrefix("utun"), let n = Int(name.dropFirst(4)) else {
            return Int.max
        }
        return n
    }

    private static func routedUtunInterfaceNames(among utunNames: Set<String>) -> Set<String> {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP2, 0]
        var bufferSize: size_t = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &bufferSize, nil, 0) == 0, bufferSize > 0 else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: bufferSize)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &bufferSize, nil, 0) == 0 else {
            return []
        }

        var matched: Set<String> = []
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

            let foundName: String? = buffer.withUnsafeBytes { raw -> String? in
                guard let base = raw.baseAddress else { return nil }
                let hdr = base.advanced(by: offset).assumingMemoryBound(to: rt_msghdr2.self).pointee
                let ifIndex = UInt32(hdr.rtm_index)
                guard ifIndex != 0 else { return nil }

                var ifNameBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(ifIndex, &ifNameBuf) != nil else { return nil }
                let ifName = cStringFromBuffer(ifNameBuf)
                guard utunNames.contains(ifName) else { return nil }
                guard (hdr.rtm_flags & RTF_HOST) == 0 else { return nil }

                // Parse RTA_DST and compressed XNU RTA_NETMASK sockaddrs after rt_msghdr2.
                let msgEnd = offset + msgLen
                var saOffset = offset + MemoryLayout<rt_msghdr2>.size
                var dstIP: UInt32?
                var netmask: UInt32?

                for bit in 0..<8 {
                    let flag = Int32(1 << bit)
                    guard (hdr.rtm_addrs & flag) != 0 else { continue }
                    guard saOffset < msgEnd else { break }
                    let saLen = Int(raw[saOffset])
                    let saFamily: UInt8 = (saOffset + 1 < msgEnd) ? raw[saOffset + 1] : 0
                    let alignedLen = saLen > 0 ? ((saLen + 3) & ~3) : MemoryLayout<UInt32>.size

                    if flag == RTAX_DST_BIT {
                        if saLen == 0 {
                            dstIP = 0
                        } else if saFamily == UInt8(AF_INET), saLen >= 8, saOffset + 8 <= msgEnd {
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

                guard let dst = dstIP, let mask = netmask else { return nil }
                return isTunnelTrafficRoute(destination: dst, netmask: mask) ? ifName : nil
            }

            if let foundName {
                matched.insert(foundName)
            }
            offset += msgLen
        }
        return matched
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

    /// Matches IPv4 routes indicating a TUN carries general internet traffic:
    /// either a default route (`0.0.0.0/0`) or public split routes (`0.0.0.0/1`, `128.0.0.0/1`, `1.0.0.0/8`, etc.).
    public static func isTunnelTrafficRoute(destination: UInt32, netmask: UInt32) -> Bool {
        // Full default route 0.0.0.0/0 on utun (e.g. WireGuard, NEPacketTunnelProvider VPNs).
        if destination == 0x0000_0000 && netmask == 0x0000_0000 {
            return true
        }
        // Common TUN split routes: 0.0.0.0/1, 128.0.0.0/1, 1.0.0.0/8, 2.0.0.0/7, etc.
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

    /// System stack probe using normal DNS + HTTP/HTTPS (globally reachable primary + fallbacks).
    public static func runSystemStackProbe() async -> ProbeResult {
        let primary = await httpProbe(urlString: primaryStackProbeURL)
        if primary.reachable {
            return ProbeResult(
                name: "System Stack Probe",
                reachable: true,
                latencyMs: primary.latencyMs,
                detail: primary.detail ?? "HTTP OK"
            )
        }

        var errors: [String] = [primary.detail ?? "err"]
        for fallbackURL in fallbackStackProbeURLs {
            let fallback = await httpProbe(urlString: fallbackURL)
            if fallback.reachable {
                return ProbeResult(
                    name: "System Stack Probe",
                    reachable: true,
                    latencyMs: fallback.latencyMs,
                    detail: fallback.detail ?? "备用端点可达"
                )
            }
            errors.append(fallback.detail ?? "err")
        }

        return ProbeResult(
            name: "System Stack Probe",
            reachable: false,
            latencyMs: nil,
            detail: "主备端点均失败 (\(errors.joined(separator: " / ")))"
        )
    }

    public static func runFullDiagnostics(
        interfaceName: String?,
        gatewayIP: String?,
        primaryInterface: String?,
        pfAnchorStatus: PFAnchorStatus,
        isFirstAttempt: Bool = false
    ) async -> DiagnosticsReport {
        let activeTUNs = detectActiveTUNInterfaces(forceRefresh: true)
        let hasOtherInterface = hasOtherActivePhysicalInterface(excluding: interfaceName)
        let direct = runUSBDirectProbe(interfaceName: interfaceName, gatewayIP: gatewayIP)
        let stack = await runSystemStackProbe()

        var warnings: [DiagnosticWarning] = []
        if let hint = classifyProbeOutcome(
            directReachable: direct.reachable,
            stackReachable: stack.reachable,
            hasOtherActiveInterface: hasOtherInterface,
            activeTUNInterfaces: activeTUNs,
            isFirstAttempt: isFirstAttempt
        ) {
            warnings.append(hint)
        }

        return DiagnosticsReport(
            directProbe: direct,
            stackProbe: stack,
            activeTUNInterfaces: activeTUNs,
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

    private static func cStringFromBuffer(_ buffer: [CChar]) -> String {
        buffer.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return "" }
            let len = strnlen(base, ptr.count)
            return String(decoding: UnsafeRawBufferPointer(start: base, count: len), as: UTF8.self)
        }
    }
}
