import AppKit
import Foundation
import Observation
import ServiceManagement
import SharedIPC

@MainActor
@Observable
final class AppViewModel {
    var snapshot: ConnectionSnapshot = .idle
    var metrics: TrafficMetrics = TrafficMetrics()
    var config: AppConfig = .default
    var warnings: [DiagnosticWarning] = []
    var diagnosticsReport: DiagnosticsReport?
    var isHelperConnected: Bool = false
    var isRunningDiagnostics: Bool = false
    var isResettingNetwork: Bool = false
    var launchAtLogin: Bool = false
    var statusMessage: String?
    var adbStatus: ADBStatus = .unavailable
    var dnsChoice: DNSPolicyChoice = DNSPolicyChoice(policy: AppConfig.default.dnsPolicy)
    var customDNSInput: String = ""
    var customADBPathInput: String = ""
    var selectedSettingsTab: SettingsTab = .general

    let isPreviewMode: Bool
    let settingsWindowHelper = SettingsWindowHelper()

    private let ipcClient = HelperIPCClient()
    private let adbController = ADBTriggerController()
    private var eventLoopTask: Task<Void, Never>?
    private var hasStarted = false

    init() {
        let previewEnv = ProcessInfo.processInfo.environment["ANDROID_USB_MAC_PREVIEW_MODE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        if let previewEnv, !previewEnv.isEmpty {
            isPreviewMode = true
            applyPreviewState(mode: previewEnv)
        } else {
            isPreviewMode = false
            launchAtLogin = Self.readLaunchAtLoginStatus()
        }
    }

    var isConnected: Bool {
        snapshot.phase == .connected
    }

    var isTransitioning: Bool {
        switch snapshot.phase {
        case .deviceDetected, .adbTriggering, .negotiatingLink, .configuringNetwork, .disconnecting:
            return true
        case .idle, .waitingUserToggle, .connected, .error:
            return false
        }
    }

    var hasWarnings: Bool {
        !warnings.isEmpty || snapshot.phase == .error
    }

    var phaseTitle: String {
        if !config.enabled {
            return "已暂停"
        }
        switch snapshot.phase {
        case .idle:
            return "未连接手机"
        case .deviceDetected:
            return "已发现手机"
        case .waitingUserToggle:
            return "等待开启 USB 网络共享"
        case .adbTriggering:
            return "正在自动开启 USB 网络共享"
        case .negotiatingLink:
            return "正在连接手机"
        case .configuringNetwork:
            return "正在接入网络"
        case .connected:
            return "已连接 USB 网络"
        case .disconnecting:
            return "正在断开连接"
        case .error:
            return "连接出现问题"
        }
    }

    var phaseSubtitle: String {
        if !config.enabled {
            return "打开右侧开关即可恢复 USB 网络共享"
        }
        if isPreviewMode {
            if let deviceName = snapshot.deviceName, !deviceName.isEmpty {
                return deviceName
            }
            return "预览模式 · 用数据线连接 Android 手机"
        }
        if !isHelperConnected {
            return "后台服务未启动"
        }
        if let deviceName = snapshot.deviceName, !deviceName.isEmpty {
            return deviceName
        }
        return "用数据线连接 Android 手机"
    }

    var transitioningHint: String {
        switch snapshot.phase {
        case .deviceDetected:
            return "已识别手机，正在准备连接…"
        case .adbTriggering:
            return "正在尝试自动开启手机「USB 网络共享」…"
        case .negotiatingLink:
            return "已识别手机，正在建立连接…"
        case .configuringNetwork:
            return "正在为 Mac 配置网络，请稍候…"
        case .disconnecting:
            return "正在安全断开并恢复网络…"
        default:
            return "正在处理中，请稍候…"
        }
    }

    var isUSBPrimaryRoute: Bool {
        snapshot.interfaceName != nil && snapshot.interfaceName == snapshot.primaryInterface
    }

    var friendlyPrimaryRouteText: String {
        if isUSBPrimaryRoute {
            return "手机 USB 优先"
        }
        if snapshot.primaryInterface != nil {
            return "其他网络优先"
        }
        return "正在切换…"
    }

    var friendlyProxySummary: String {
        if let primaryTUN = snapshot.primaryTUNInterface {
            let trimmedOwner = primaryTUN.ownerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var result = trimmedOwner.isEmpty ? "运行中" : trimmedOwner
            if snapshot.activeTUNInterfaces.count > 1 {
                result += " 等 \(snapshot.activeTUNInterfaces.count) 个"
            }
            return result
        }
        return "直连"
    }

    var protocolBadgeText: String? {
        switch snapshot.protocolMode {
        case .rndis:
            return "RNDIS"
        case .cdcNcm:
            return "CDC-NCM"
        case .cdcEcm:
            return "CDC-ECM"
        case nil:
            return nil
        }
    }

    var pfProtectionLabel: String {
        switch snapshot.pfAnchorStatus {
        case .active:
            return "已开启（\(IPCConstants.pfAnchorName)）"
        case .inactive:
            return "未激活"
        case .error:
            return "异常"
        }
    }

    var menuBarSymbolName: String {
        if hasWarnings {
            return "exclamationmark.triangle.fill"
        }
        switch snapshot.phase {
        case .connected:
            return "cable.connector.horizontal"
        case .deviceDetected, .adbTriggering, .negotiatingLink, .configuringNetwork, .disconnecting:
            return "dot.radiowaves.left.and.right"
        case .idle, .waitingUserToggle:
            return "cable.connector"
        case .error:
            return "exclamationmark.triangle.fill"
        }
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        Task {
            await refreshADBStatus()
        }

        guard !isPreviewMode else { return }

        eventLoopTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.ipcClient.events()
            await self.ipcClient.start()
            for await event in stream {
                if Task.isCancelled { break }
                self.handleIPCEvent(event)
            }
        }
    }

    func refreshADBStatus() async {
        let customPath = config.customADBPath
        let detected = await adbController.detectADB(customPath: customPath)
        adbStatus = detected
    }

    func setEnabled(_ enabled: Bool) {
        config.enabled = enabled
        guard !isPreviewMode else { return }
        Task {
            let ok = await ipcClient.send(.setEnabled(enabled))
            if !ok {
                statusMessage = "未连接到后台服务，已暂存设置。"
            }
        }
    }

    func pushConfig() {
        let addresses = parseCustomDNSAddresses(from: customDNSInput)
        config.dnsPolicy = dnsChoice.makePolicy(customAddresses: addresses)
        let trimmedADB = customADBPathInput.trimmingCharacters(in: .whitespacesAndNewlines)
        config.customADBPath = trimmedADB.isEmpty ? nil : trimmedADB

        Task {
            await refreshADBStatus()
        }

        guard !isPreviewMode else { return }
        let updatedConfig = config
        Task {
            _ = await ipcClient.send(.updateConfig(updatedConfig))
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isPreviewMode else {
            launchAtLogin = enabled
            return
        }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            launchAtLogin = false
            statusMessage = "请将应用安装至「应用程序」目录后再启用开机启动。"
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = Self.readLaunchAtLoginStatus()
            statusMessage = nil
        } catch {
            launchAtLogin = Self.readLaunchAtLoginStatus()
            statusMessage = "更新开机启动失败：\(error.localizedDescription)"
        }
    }

    func runDiagnostics() {
        isRunningDiagnostics = true
        statusMessage = nil

        if isPreviewMode {
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                self.diagnosticsReport = DiagnosticsReport(
                    directProbe: ProbeResult(name: "USB 直连探针", reachable: true, latencyMs: 28.4, detail: "1.1.1.1:443"),
                    stackProbe: ProbeResult(name: "系统默认栈探针", reachable: true, latencyMs: 41.2, detail: "captive.apple.com"),
                    activeTUNInterfaces: self.snapshot.activeTUNInterfaces,
                    primaryInterface: self.snapshot.primaryInterface,
                    pfAnchorStatus: self.snapshot.pfAnchorStatus,
                    warnings: self.warnings
                )
                self.isRunningDiagnostics = false
            }
            return
        }

        Task {
            let ok = await ipcClient.send(.runDiagnostics)
            if !ok {
                self.isRunningDiagnostics = false
                self.statusMessage = "未连接到后台服务，无法运行诊断。"
            }
        }
    }

    func resetNetworkState() {
        isResettingNetwork = true
        statusMessage = nil

        if isPreviewMode {
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                self.warnings.removeAll()
                self.isResettingNetwork = false
                self.statusMessage = "预览模式：已模拟重置网络状态。"
            }
            return
        }

        Task {
            let ok = await ipcClient.send(.resetNetworkState)
            self.isResettingNetwork = false
            if ok {
                self.statusMessage = "已向后台服务发送网络状态重置指令。"
            } else {
                self.statusMessage = "未连接到后台服务，无法重置网络。"
            }
        }
    }

    func copyConnectionDetailsToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(buildDiagnosticLogText(), forType: .string)
        statusMessage = "已复制连接详情到剪贴板。"
    }

    func exportDiagnosticLog() {
        let panel = NSSavePanel()
        panel.title = "导出诊断日志"
        panel.nameFieldStringValue = "android-usb-mac-diagnostics.txt"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.plainText]

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let reportText = buildDiagnosticLogText()
        do {
            try reportText.write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "诊断日志已导出。"
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    func quitApp() {
        eventLoopTask?.cancel()
        Task {
            await ipcClient.stop()
        }
        NSApp.terminate(nil)
    }

    private func handleIPCEvent(_ event: HelperIPCClientEvent) {
        switch event {
        case .connectionStateChanged(let connected):
            isHelperConnected = connected
            if !connected {
                snapshot = .idle
                metrics = TrafficMetrics()
                isRunningDiagnostics = false
            }

        case .received(let ipcEvent):
            switch ipcEvent {
            case .stateChanged(let newSnapshot):
                snapshot = newSnapshot
                if newSnapshot.phase == .connected {
                    Task {
                        await adbController.resetNotificationCooldown()
                    }
                }
            case .metricsUpdated(let newMetrics):
                metrics = newMetrics
            case .warningRaised(let warning):
                if !warnings.contains(where: { $0.kind == warning.kind && $0.message == warning.message }) {
                    warnings.insert(warning, at: 0)
                    if warnings.count > 5 {
                        warnings.removeLast()
                    }
                }
            case .diagnosticsCompleted(let report):
                diagnosticsReport = report
                isRunningDiagnostics = false
                if !report.warnings.isEmpty {
                    warnings = report.warnings
                }
            case .adbTriggerRequested(let usbSerial, _):
                guard config.enableADBAutoTrigger else {
                    Task {
                        _ = await ipcClient.send(.adbTriggerCompleted(.failed("ADB auto trigger disabled")))
                    }
                    return
                }
                let customPath = config.customADBPath
                Task {
                    let outcome = await adbController.triggerRNDIS(
                        targetSerial: usbSerial,
                        customADBPath: customPath
                    )
                    _ = await ipcClient.send(.adbTriggerCompleted(outcome))
                }
            case .commandAck(_, let ok, let errorMessage):
                if !ok, let errorMessage {
                    statusMessage = errorMessage
                }
            }
        }
    }

    private func parseCustomDNSAddresses(from input: String) -> [String] {
        input
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func buildDiagnosticLogText() -> String {
        var lines: [String] = [
            "Android-USB-Mac Diagnostics Report",
            "Generated: \(ISO8601DateFormatter().string(from: Date()))",
            "Preview Mode: \(isPreviewMode)",
            "Helper Connected: \(isHelperConnected)",
            "Phase: \(snapshot.phase.rawValue)",
            "Device: \(snapshot.deviceName ?? "N/A")",
            "Serial: \(Self.redactedSerial(snapshot.usbSerial))",
            "Protocol: \(snapshot.protocolMode?.rawValue ?? "N/A")",
            "Interface: \(snapshot.interfaceName ?? "N/A")",
            "IPv4: \(snapshot.ipv4Address ?? "N/A")",
            "Gateway: \(snapshot.gatewayAddress ?? "N/A")",
            "DNS: \(snapshot.dnsServers.joined(separator: ", "))",
            "PrimaryInterface: \(snapshot.primaryInterface ?? "N/A")",
            "Active TUN: \(Self.formatTUNInterfacesForLog(snapshot.activeTUNInterfaces))",
            "pf Anchor Status: \(snapshot.pfAnchorStatus.rawValue)",
            "Throughput: down=\(SpeedFormatter.formatBytesPerSecond(metrics.rxBytesPerSecond)), up=\(SpeedFormatter.formatBytesPerSecond(metrics.txBytesPerSecond))",
            "Totals: rx=\(metrics.totalRxBytes), tx=\(metrics.totalTxBytes), drops=\(metrics.drops)",
            "ADB Status: \(adbStatus.displayText)",
        ]

        if let diagnosticsReport {
            lines.append("Direct Probe: reachable=\(diagnosticsReport.directProbe.reachable), latencyMs=\(diagnosticsReport.directProbe.latencyMs.map { String(format: "%.1f", $0) } ?? "N/A"), detail=\(diagnosticsReport.directProbe.detail ?? "N/A")")
            lines.append("Stack Probe: reachable=\(diagnosticsReport.stackProbe.reachable), latencyMs=\(diagnosticsReport.stackProbe.latencyMs.map { String(format: "%.1f", $0) } ?? "N/A"), detail=\(diagnosticsReport.stackProbe.detail ?? "N/A")")
        }

        if !warnings.isEmpty {
            lines.append("Warnings:")
            for warning in warnings {
                lines.append("  - [\(warning.kind.rawValue)] \(warning.message) | \(warning.suggestion ?? "")")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private static func redactedSerial(_ serial: String?) -> String {
        guard let serial = serial?.trimmingCharacters(in: .whitespacesAndNewlines), !serial.isEmpty else {
            return "N/A"
        }
        guard serial.count > 4 else {
            return "****"
        }
        return "****\(serial.suffix(4))"
    }

    private static func formatTUNInterfacesForLog(_ interfaces: [TUNInterfaceInfo]) -> String {
        guard !interfaces.isEmpty else { return "None" }
        return interfaces.map { info in
            if let ip = info.ipv4Address?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty {
                return "\(info.displayLabel) [\(ip)]"
            }
            return info.displayLabel
        }
        .joined(separator: ", ")
    }

    private func applyPreviewState(mode: String) {
        isHelperConnected = true
        launchAtLogin = true

        switch mode {
        case "warning":
            snapshot = ConnectionSnapshot(
                phase: .connected,
                deviceName: "Android Device (Preview)",
                usbSerial: "PREVIEW-0001",
                locationID: 0x0110_0000,
                protocolMode: .rndis,
                interfaceName: "feth10",
                ipv4Address: "192.168.42.128",
                gatewayAddress: "192.168.42.129",
                dnsServers: DNSPolicy.localeDefault().resolvedAddresses,
                primaryInterface: "feth10",
                pfAnchorStatus: .active,
                activeTUNInterfaces: [
                    TUNInterfaceInfo(interfaceName: "utun4", ownerName: "VPN / Proxy", ipv4Address: "198.18.0.1"),
                ]
            )
            metrics = TrafficMetrics(
                rxBytesPerSecond: 18_400_000,
                txBytesPerSecond: 2_650_000,
                totalRxBytes: 1_420_000_000,
                totalTxBytes: 185_000_000,
                rxPackets: 1_120_340,
                txPackets: 312_450,
                drops: 0
            )
            warnings = [
                DiagnosticWarning(
                    kind: .subnetOverlap,
                    message: "检测到与其他网络接口网段重叠（192.168.42.0/24）。",
                    suggestion: "请尝试在手机端关闭并重新打开一次「USB 网络共享」，或在冲突网络侧调整网段。"
                ),
                DiagnosticWarning(
                    kind: .staleProxyConnections,
                    message: "USB 网络已就绪，存量代理连接仍在切换。",
                    suggestion: "如使用代理或 VPN 客户端，可在客户端中关闭现有连接以立即生效，或等待自动重连。"
                ),
            ]

        case "idle":
            snapshot = .idle
            metrics = TrafficMetrics()
            warnings = []

        default: // "connected"
            snapshot = ConnectionSnapshot(
                phase: .connected,
                deviceName: "Android Device (Preview)",
                usbSerial: "PREVIEW-0001",
                locationID: 0x0110_0000,
                protocolMode: .rndis,
                interfaceName: "feth10",
                ipv4Address: "192.168.42.128",
                gatewayAddress: "192.168.42.129",
                dnsServers: DNSPolicy.localeDefault().resolvedAddresses,
                primaryInterface: "feth10",
                pfAnchorStatus: .active,
                activeTUNInterfaces: [
                    TUNInterfaceInfo(interfaceName: "utun4", ownerName: "VPN / Proxy", ipv4Address: "198.18.0.1"),
                ]
            )
            metrics = TrafficMetrics(
                rxBytesPerSecond: 42_800_000,
                txBytesPerSecond: 6_300_000,
                totalRxBytes: 3_840_000_000,
                totalTxBytes: 412_000_000,
                rxPackets: 2_980_120,
                txPackets: 765_440,
                drops: 0
            )
            warnings = []
        }
    }

    private static func readLaunchAtLoginStatus() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return SMAppService.mainApp.status == .enabled
    }
}
