import SwiftUI

struct MenuBarLabelView: View {
    let viewModel: AppViewModel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: viewModel.menuBarSymbolName)
                .symbolRenderingMode(viewModel.isConnected || viewModel.hasWarnings ? .hierarchical : .monochrome)
                .opacity(viewModel.isConnected || viewModel.isTransitioning || viewModel.hasWarnings ? 1.0 : 0.65)
                .symbolEffect(.pulse, options: .repeating, isActive: viewModel.isTransitioning)

            if viewModel.isConnected && viewModel.config.showSpeedInMenuBar {
                Text("↓\(SpeedFormatter.formatCompactMenuBarRate(viewModel.metrics.rxBytesPerSecond)) ↑\(SpeedFormatter.formatCompactMenuBarRate(viewModel.metrics.txBytesPerSecond))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if viewModel.isConnected {
            let down = SpeedFormatter.formatBytesPerSecond(viewModel.metrics.rxBytesPerSecond)
            let up = SpeedFormatter.formatBytesPerSecond(viewModel.metrics.txBytesPerSecond)
            return "Android-USB-Mac，已连接，下行 \(down)，上行 \(up)"
        }
        return "Android-USB-Mac，\(viewModel.phaseTitle)"
    }
}
