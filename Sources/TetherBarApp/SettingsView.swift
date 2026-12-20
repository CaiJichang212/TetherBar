import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @State private var isADBConfigExpanded = false

    var body: some View {
        TabView(selection: $viewModel.selectedSettingsTab) {
            Tab("通用", systemImage: "gearshape", value: SettingsTab.general) {
                SettingsGeneralTabView(viewModel: viewModel)
            }

            Tab("连接详情", systemImage: "info.circle", value: SettingsTab.details) {
                SettingsDetailsTabView(viewModel: viewModel)
            }

            Tab("高级", systemImage: "wrench.and.screwdriver", value: SettingsTab.advanced) {
                SettingsAdvancedTabView(viewModel: viewModel, isADBConfigExpanded: $isADBConfigExpanded)
            }
        }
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
            if (viewModel.config.enableADBAutoTrigger || !viewModel.customADBPathInput.isEmpty)
                && !isADBConfigExpanded {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isADBConfigExpanded = true
                }
            }
            await viewModel.refreshADBStatus()
        }
        .onChange(of: viewModel.selectedSettingsTab) {
            viewModel.clearStatusMessage()
        }
    }
}
