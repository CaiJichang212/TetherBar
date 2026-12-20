import SwiftUI

struct SettingsADBConfigRowView: View {
    @Bindable var viewModel: AppViewModel
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .bold()
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12, alignment: .center)
                        .accessibilityHidden(true)

                    Text("ADB 工具配置")

                    Spacer(minLength: 8)

                    Text(viewModel.adbStatus.shortStatusText)
                        .font(.caption)
                        .foregroundStyle(viewModel.adbStatus.isAvailable ? .green : .secondary)
                        .opacity(isExpanded ? 0 : 1)
                        .accessibilityHidden(isExpanded)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "已展开" : "已折叠")

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    Divider()

                    HStack(alignment: .firstTextBaseline, spacing: 12) {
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

                        Spacer(minLength: 8)

                        Text(viewModel.adbStatus.shortStatusText)
                            .foregroundStyle(viewModel.adbStatus.isAvailable ? .green : .secondary)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("自定义 adb 路径（可选）")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            TextField("自定义 adb 路径", text: $viewModel.customADBPathInput, prompt: Text("留空自动查找"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                                .onSubmit(viewModel.pushConfig)
                                .onChange(of: viewModel.customADBPathInput) {
                                    viewModel.pushConfig()
                                }

                            Button("选择…", action: viewModel.selectCustomADBExecutable)
                                .accessibilityLabel("选择自定义 adb 可执行文件")
                        }

                        Text("默认自动查找 Homebrew、Android SDK 与系统 PATH。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
