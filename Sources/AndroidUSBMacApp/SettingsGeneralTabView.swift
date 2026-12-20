import SharedIPC
import SwiftUI

struct SettingsGeneralTabView: View {
    @Bindable var viewModel: AppViewModel
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        ScrollView {
            Form {
                Section("基础") {
                    Toggle("开机自动启动", isOn: $viewModel.launchAtLogin)
                        .onChange(of: viewModel.launchAtLogin) { _, newValue in
                            viewModel.setLaunchAtLogin(newValue)
                        }

                    Toggle(isOn: $viewModel.config.keepHighestPriority) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("优先使用手机 USB 上网")
                            Text("连接后自动设为默认网络，不会关闭或修改原有 Wi-Fi。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: viewModel.config.keepHighestPriority) {
                        viewModel.pushConfig()
                    }

                    Toggle("在菜单栏显示实时网速", isOn: $viewModel.config.showSpeedInMenuBar)
                        .onChange(of: viewModel.config.showSpeedInMenuBar) {
                            viewModel.pushConfig()
                        }
                }

                Section("网络设置") {
                    Picker("DNS 服务器", selection: $viewModel.dnsChoice) {
                        ForEach(DNSPolicyChoice.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .onChange(of: viewModel.dnsChoice) {
                        viewModel.pushConfig()
                    }

                    if viewModel.dnsChoice == .custom {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("自定义 DNS", text: $viewModel.customDNSInput, prompt: Text("例如 1.1.1.1, 8.8.8.8"))
                                .font(.system(.body, design: .monospaced))
                                .onSubmit(viewModel.pushConfig)
                                .onChange(of: viewModel.customDNSInput) {
                                    viewModel.pushConfig()
                                }

                            Text("支持填写多个 IPv4 地址，使用逗号分隔。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle(isOn: $viewModel.config.enablePFIPv6Protection) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("防止 IPv6 流量绕行")
                            Text("避免部分请求绕过手机网络或代理，不会修改原有 Wi-Fi 设置。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: viewModel.config.enablePFIPv6Protection) {
                        viewModel.pushConfig()
                    }
                }

                if let statusMessage = viewModel.statusMessage, !statusMessage.isEmpty {
                    Section {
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
