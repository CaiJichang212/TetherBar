import Foundation

struct ADBStatus: Equatable, Sendable {
    let isAvailable: Bool
    let resolvedPath: String?

    var displayText: String {
        if let resolvedPath {
            return "已检测到 adb：\(resolvedPath)"
        }
        return "未检测到 adb（可运行 brew install android-platform-tools）"
    }

    static let unavailable = ADBStatus(isAvailable: false, resolvedPath: nil)
}
