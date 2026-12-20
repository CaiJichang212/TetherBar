import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @State private var tabHeights: [SettingsTab: CGFloat] = [:]

    private var maxContentHeight: CGFloat {
        max(360, (NSScreen.main?.visibleFrame.height ?? 900) - 160)
    }

    private var targetHeight: CGFloat {
        let defaultHeight: CGFloat
        switch viewModel.selectedSettingsTab {
        case .general:
            defaultHeight = 310
        case .details:
            defaultHeight = 640
        case .advanced:
            defaultHeight = 260
        }
        let raw = tabHeights[viewModel.selectedSettingsTab] ?? defaultHeight
        return min(max(raw, 200), maxContentHeight)
    }

    var body: some View {
        TabView(selection: $viewModel.selectedSettingsTab) {
            Tab("通用", systemImage: "gearshape", value: SettingsTab.general) {
                SettingsGeneralTabView(viewModel: viewModel) { height in
                    updateHeight(height, for: .general)
                }
            }

            Tab("连接详情", systemImage: "info.circle", value: SettingsTab.details) {
                SettingsDetailsTabView(viewModel: viewModel) { height in
                    updateHeight(height, for: .details)
                }
            }

            Tab("高级", systemImage: "wrench.and.screwdriver", value: SettingsTab.advanced) {
                SettingsAdvancedTabView(viewModel: viewModel) { height in
                    updateHeight(height, for: .advanced)
                }
            }
        }
        .frame(width: 500, height: targetHeight)
        .animation(.easeInOut(duration: 0.16), value: targetHeight)
        .background {
            HStack(spacing: 0) {
                Button("通用") { viewModel.selectedSettingsTab = .general }
                    .keyboardShortcut("1", modifiers: .command)
                Button("连接详情") { viewModel.selectedSettingsTab = .details }
                    .keyboardShortcut("2", modifiers: .command)
                Button("高级") { viewModel.selectedSettingsTab = .advanced }
                    .keyboardShortcut("3", modifiers: .command)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .task {
            await viewModel.refreshADBStatus()
        }
        .onChange(of: viewModel.selectedSettingsTab) {
            viewModel.clearStatusMessage()
        }
    }

    private func updateHeight(_ newHeight: CGFloat, for tab: SettingsTab) {
        let rounded = ceil(newHeight)
        guard rounded > 0 else { return }
        if abs((tabHeights[tab] ?? 0) - rounded) > 1 {
            tabHeights[tab] = rounded
        }
    }
}
