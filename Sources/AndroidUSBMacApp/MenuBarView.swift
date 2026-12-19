import SharedIPC
import SwiftUI

struct MenuBarView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MenuBarHeaderView(viewModel: viewModel)

            if viewModel.isConnected {
                MenuBarSpeedRowView(metrics: viewModel.metrics)
            }

            MenuBarDetailsCardView(
                snapshot: viewModel.snapshot,
                protocolBadgeText: viewModel.protocolBadgeText,
                pfProtectionLabel: viewModel.pfProtectionLabel
            )

            if let report = viewModel.diagnosticsReport {
                diagnosticsSummary(report)
            }

            if viewModel.hasWarnings {
                MenuBarWarningBannerView(
                    warnings: viewModel.warnings,
                    errorMessage: viewModel.snapshot.lastErrorMessage
                )
            }

            Divider()

            HStack(spacing: 8) {
                Button(action: viewModel.runDiagnostics) {
                    if viewModel.isRunningDiagnostics {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("运行诊断", systemImage: "stethoscope")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.isRunningDiagnostics)
                .accessibilityLabel("运行双探针网络诊断")

                Spacer()

                Button("设置...", systemImage: "gearshape", action: openSettingsWindow)
                    .buttonStyle(.borderless)
                    .controlSize(.small)

                Button("退出", systemImage: "power", action: viewModel.quitApp)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 320)
        .task {
            viewModel.start()
        }
    }

    private func diagnosticsSummary(_ report: DiagnosticsReport) -> some View {
        HStack(spacing: 8) {
            Label(
                report.directProbe.reachable ? "直连正常" : "直连异常",
                systemImage: report.directProbe.reachable ? "checkmark.circle.fill" : "xmark.circle.fill"
            )
            .font(.caption2)
            .foregroundStyle(report.directProbe.reachable ? .green : .red)

            if let ms = report.directProbe.latencyMs {
                Text("\(String(format: "%.0f", ms)) ms")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            Label(
                report.stackProbe.reachable ? "系统栈正常" : "系统栈超时",
                systemImage: report.stackProbe.reachable ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
            )
            .font(.caption2)
            .foregroundStyle(report.stackProbe.reachable ? .green : .orange)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
    }

    private func openSettingsWindow() {
        viewModel.settingsWindowHelper.prepareToOpenSettings()
        openSettings()
        viewModel.settingsWindowHelper.focusSettingsWindowAfterOpening()
        dismiss()
    }
}
