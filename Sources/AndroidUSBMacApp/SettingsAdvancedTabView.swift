import SharedIPC
import SwiftUI

struct SettingsAdvancedTabView: View {
    @Bindable var viewModel: AppViewModel
    let onHeightChange: (CGFloat) -> Void
    @State private var showingResetConfirmation = false
    @State private var isADBConfigExpanded = false

    var body: some View {
        ScrollView {
            Form {
                Section {
                    Toggle(isOn: $viewModel.config.enableADBAutoTrigger) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("插线时自动开启 USB 网络共享")
                            Text("需先在手机开启并授权「USB 调试」；若被手机系统限制，将自动打开设置页以便手动开启。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: viewModel.config.enableADBAutoTrigger) { _, newValue in
                        viewModel.pushConfig()
                        if newValue {
                            isADBConfigExpanded = true
                        }
                    }

                    DisclosureGroup("ADB 工具配置", isExpanded: $isADBConfigExpanded) {
                        LabeledContent {
                            Text(viewModel.adbStatus.shortStatusText)
                                .foregroundStyle(viewModel.adbStatus.isAvailable ? .green : .secondary)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("工具状态")
                                if let path = viewModel.adbStatus.resolvedPath {
                                    Text(path)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                } else {
                                    Text("可通过 Homebrew 安装 android-platform-tools，或使用 Android SDK 自带的 adb。")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("自定义 adb 路径（可选）")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            TextField("自定义 adb 路径", text: $viewModel.customADBPathInput, prompt: Text("留空自动查找"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                                .onSubmit(viewModel.pushConfig)
                                .onChange(of: viewModel.customADBPathInput) {
                                    viewModel.pushConfig()
                                }

                            Text("默认自动查找 Homebrew、Android SDK 与系统 PATH。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("ADB 自动开启（可选）")
                } footer: {
                    Text("手动关闭「USB 网络共享」后，15 秒内不会重复触发自动开启。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("维护与故障恢复") {
                    HStack {
                        Button("导出诊断日志", systemImage: "square.and.arrow.up", action: viewModel.exportDiagnosticLog)
                            .keyboardShortcut("e", modifiers: [.command, .shift])
                            .help("导出诊断日志 (⌘⇧E)")

                        Spacer()

                        Button("一键重置网络状态", systemImage: "arrow.counterclockwise", role: .destructive) {
                            showingResetConfirmation = true
                        }
                        .disabled(viewModel.isResettingNetwork)
                    }

                    if let statusMessage = viewModel.statusMessage(for: .advanced) {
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
        .confirmationDialog(
            "确定重置本应用的网络状态？",
            isPresented: $showingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("重置网络状态", role: .destructive, action: viewModel.resetNetworkState)
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清理本应用创建的 USB 虚拟网络配置与防绕行规则，不会影响 Mac 原有的 Wi-Fi 或有线网络设置。")
        }
        .onAppear {
            isADBConfigExpanded = viewModel.config.enableADBAutoTrigger || !viewModel.customADBPathInput.isEmpty
        }
    }
}
