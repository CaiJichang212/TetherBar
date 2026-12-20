import SharedIPC
import SwiftUI

struct SettingsDetailsTabView: View {
    let viewModel: AppViewModel
    let onHeightChange: (CGFloat) -> Void

    private var statusDotColor: Color {
        if !viewModel.config.enabled {
            return .secondary
        }
        if viewModel.hasWarnings || (!viewModel.isHelperConnected && !viewModel.isPreviewMode) {
            return .orange
        }
        if viewModel.isActivelyConnected {
            return .green
        }
        if viewModel.isTransitioning {
            return .blue
        }
        return .secondary.opacity(0.6)
    }

    var body: some View {
        ScrollView {
            Form {
                Section("设备与网络") {
                    LabeledContent("连接状态") {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 8, height: 8)
                            Text(viewModel.phaseTitle)
                        }
                    }

                    LabeledContent("后台服务") {
                        Text(viewModel.isHelperConnected ? "已就绪" : "未启动")
                            .foregroundStyle(viewModel.isHelperConnected ? .green : .orange)
                    }

                    LabeledContent("设备名称") {
                        if let name = viewModel.snapshot.deviceName, !name.isEmpty {
                            Text(name)
                                .textSelection(.enabled)
                        } else {
                            Text("—")
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("传输协议") {
                        if let badge = viewModel.protocolBadgeText {
                            Text(badge)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(.blue.opacity(0.14), in: .capsule)
                        } else {
                            Text("—")
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("USB 虚拟网卡") {
                        Text(viewModel.snapshot.interfaceName ?? "—")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    LabeledContent("IPv4 地址") {
                        Text(viewModel.snapshot.ipv4Address ?? "—")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    LabeledContent("网关地址") {
                        Text(viewModel.snapshot.gatewayAddress ?? "—")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    LabeledContent("当前 DNS") {
                        if !viewModel.snapshot.dnsServers.isEmpty {
                            Text(viewModel.snapshot.dnsServers.joined(separator: ", "))
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                        } else if viewModel.isActivelyConnected {
                            Text("跟随手机 (DHCP)")
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        } else {
                            Text("—")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("路由与防护") {
                    LabeledContent("系统主出口") {
                        Text(viewModel.snapshot.primaryInterface ?? "—")
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    LabeledContent("VPN / 代理 TUN") {
                        if viewModel.snapshot.activeTUNInterfaces.isEmpty {
                            Text("无（直连）")
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .trailing, spacing: 4) {
                                ForEach(viewModel.snapshot.activeTUNInterfaces, id: \.self) { info in
                                    VStack(alignment: .trailing, spacing: 1) {
                                        Text(info.displayLabel)
                                            .textSelection(.enabled)
                                        if let ipv4 = info.ipv4Address, !ipv4.isEmpty {
                                            Text(ipv4)
                                                .font(.system(.caption, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .textSelection(.enabled)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    LabeledContent("IPv6 防护 (pf)") {
                        Text(viewModel.pfProtectionLabel)
                            .foregroundStyle(viewModel.snapshot.pfAnchorStatus == .error ? .orange : .primary)
                            .textSelection(.enabled)
                    }
                }

                if viewModel.isConnected || viewModel.metrics.totalRxBytes > 0 || viewModel.metrics.totalTxBytes > 0 {
                    Section("流量统计") {
                        LabeledContent("实时速率") {
                            Text("↓ \(SpeedFormatter.formatBytesPerSecond(viewModel.metrics.rxBytesPerSecond))  ↑ \(SpeedFormatter.formatBytesPerSecond(viewModel.metrics.txBytesPerSecond))")
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                        }

                        LabeledContent("累计流量") {
                            Text("下载 \(SpeedFormatter.formatTotalBytes(viewModel.metrics.totalRxBytes)) · 上传 \(SpeedFormatter.formatTotalBytes(viewModel.metrics.totalTxBytes))")
                                .textSelection(.enabled)
                        }

                        LabeledContent("数据包") {
                            Text("接收 \(viewModel.metrics.rxPackets) · 发送 \(viewModel.metrics.txPackets)" + (viewModel.metrics.drops > 0 ? " · 丢包 \(viewModel.metrics.drops)" : ""))
                                .textSelection(.enabled)
                        }
                    }
                }

                Section("双探针诊断") {
                    if let report = viewModel.diagnosticsReport {
                        LabeledContent("USB 直连探针") {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(spacing: 4) {
                                    Image(systemName: report.directProbe.reachable ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(report.directProbe.reachable ? .green : .red)
                                    Text(report.directProbe.reachable ? "可达" : "不可达")
                                        .foregroundStyle(report.directProbe.reachable ? .green : .red)
                                    if let latency = report.directProbe.latencyMs {
                                        Text(String(format: "%.1f ms", latency))
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if let detail = report.directProbe.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }

                        LabeledContent("系统默认栈探针") {
                            VStack(alignment: .trailing, spacing: 2) {
                                HStack(spacing: 4) {
                                    Image(systemName: report.stackProbe.reachable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(report.stackProbe.reachable ? .green : .orange)
                                    Text(report.stackProbe.reachable ? "可达" : "不可达")
                                        .foregroundStyle(report.stackProbe.reachable ? .green : .orange)
                                    if let latency = report.stackProbe.latencyMs {
                                        Text(String(format: "%.1f ms", latency))
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                if let detail = report.stackProbe.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    } else {
                        Text("点击下方按钮可检测 USB 通道与系统网络连通性。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Button(action: viewModel.runDiagnostics) {
                            if viewModel.isRunningDiagnostics {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Label("运行网络检测", systemImage: "stethoscope")
                            }
                        }
                        .disabled(viewModel.isRunningDiagnostics)
                        .keyboardShortcut("r", modifiers: .command)
                        .help("运行网络检测 (⌘R)")

                        Spacer()

                        Button("复制连接详情", systemImage: "doc.on.doc", action: viewModel.copyConnectionDetailsToPasteboard)
                            .keyboardShortcut("c", modifiers: [.command, .shift])
                            .help("复制全部连接详情 (⌘⇧C)")
                    }

                    if let statusMessage = viewModel.statusMessage(for: .details) {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                onHeightChange(newHeight)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
