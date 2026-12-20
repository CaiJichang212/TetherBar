import SharedIPC
import SwiftUI

struct MenuBarView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuBarHeaderView(viewModel: viewModel)

            if viewModel.isActivelyConnected {
                MenuBarSpeedRowView(metrics: viewModel.metrics)

                MenuBarStatusSummaryView(
                    snapshot: viewModel.snapshot,
                    isUSBPrimaryRoute: viewModel.isUSBPrimaryRoute,
                    primaryRouteText: viewModel.friendlyPrimaryRouteText,
                    proxySummary: viewModel.friendlyProxySummary,
                    onOpenDetails: openDetailsTab
                )
            } else {
                MenuBarGuideCardView(
                    isEnabled: viewModel.config.enabled,
                    isHelperConnected: viewModel.isHelperConnected,
                    isPreviewMode: viewModel.isPreviewMode,
                    phase: viewModel.snapshot.phase,
                    deviceName: viewModel.snapshot.deviceName,
                    transitioningHint: viewModel.transitioningHint,
                    isTransitioning: viewModel.isTransitioning
                )
            }

            if let report = viewModel.diagnosticsReport {
                MenuBarDiagnosticsBannerView(
                    report: report,
                    onOpenDetails: openDetailsTab
                )
            }

            if viewModel.hasVisibleMenuBarWarnings {
                MenuBarWarningBannerView(
                    warnings: viewModel.menuBarWarnings,
                    errorMessage: viewModel.snapshot.lastErrorMessage
                )
            }

            Divider()

            HStack(spacing: 6) {
                Button(action: viewModel.runDiagnostics) {
                    if viewModel.isRunningDiagnostics {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("网络检测", systemImage: "stethoscope")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!viewModel.canRunDiagnostics)
                .keyboardShortcut("r", modifiers: .command)
                .help(viewModel.canRunDiagnostics ? "运行网络检测 (⌘R)" : "请先启用服务并确保后台服务已启动")
                .accessibilityLabel("检测网络连接状态")

                Spacer()

                Button("设置...", systemImage: "gearshape", action: openGeneralSettings)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .keyboardShortcut(",", modifiers: .command)
                    .help("打开设置 (⌘,)")

                Button("退出", systemImage: "power", action: viewModel.quitApp)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut("q", modifiers: .command)
                    .help("退出应用 (⌘Q)")
            }
        }
        .padding(12)
        .frame(width: 268)
        .task {
            viewModel.start()
        }
    }

    private func openGeneralSettings() {
        openSettingsWindow(tab: .general)
    }

    private func openDetailsTab() {
        openSettingsWindow(tab: .details)
    }

    private func openSettingsWindow(tab: SettingsTab) {
        viewModel.selectedSettingsTab = tab
        viewModel.settingsWindowHelper.prepareToOpenSettings()
        openSettings()
        viewModel.settingsWindowHelper.focusSettingsWindowAfterOpening()
        dismiss()
    }
}
