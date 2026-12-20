import SwiftUI

struct MenuBarHeaderView: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.phaseTitle)
                    .font(.headline)
                    .lineLimit(1)

                if let subtitle = viewModel.phaseSubtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Toggle("启用或暂停 USB 网络共享", isOn: $viewModel.config.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("启用或暂停 USB 网络共享")
                .onChange(of: viewModel.config.enabled) { _, newValue in
                    viewModel.setEnabled(newValue)
                }
        }
    }

    private var statusColor: Color {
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
}
