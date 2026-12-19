import AppKit
import Foundation

@MainActor
final class SettingsWindowHelper {
    private var closeObserver: (any NSObjectProtocol)?

    func prepareToOpenSettings() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        installCloseObserverIfNeeded()
    }

    func focusSettingsWindowAfterOpening() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            NSApp.activate(ignoringOtherApps: true)
            for window in NSApp.windows where window.canBecomeMain && window.title.localizedCaseInsensitiveContains("设置") || window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func installCloseObserverIfNeeded() {
        guard closeObserver == nil else { return }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let closingWindow = notification.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                let isSettingsWindow =
                    closingWindow.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true
                    || closingWindow.title.localizedCaseInsensitiveContains("设置")
                    || closingWindow.title.localizedCaseInsensitiveContains("Settings")
                guard isSettingsWindow else { return }

                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let otherVisibleSettings = NSApp.windows.contains { window in
                        window !== closingWindow
                            && window.isVisible
                            && (window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true
                                || window.title.localizedCaseInsensitiveContains("设置")
                                || window.title.localizedCaseInsensitiveContains("Settings"))
                    }
                    if !otherVisibleSettings {
                        NSApp.setActivationPolicy(.accessory)
                        self.removeCloseObserver()
                    }
                }
            }
        }
    }

    private func removeCloseObserver() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
    }
}
