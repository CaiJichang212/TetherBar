import Foundation

struct ADBStatus: Equatable, Sendable {
    let isAvailable: Bool
    let resolvedPath: String?

    var displayText: String {
        if let resolvedPath {
            return "已检测到 adb：\(resolvedPath)"
        }
        return "未检测到 adb（可通过 Homebrew 安装 android-platform-tools 或使用 Android SDK Platform-Tools）"
    }

    var shortStatusText: String {
        isAvailable ? "已就绪" : "未检测到"
    }

    static let unavailable = ADBStatus(isAvailable: false, resolvedPath: nil)
}
