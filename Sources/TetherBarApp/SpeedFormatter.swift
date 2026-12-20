import Foundation

enum SpeedFormatter {
    static func formatBytesPerSecond(_ bytesPerSecond: UInt64) -> String {
        let value = Double(bytesPerSecond)
        if value < 1_000 {
            return "\(bytesPerSecond) B/s"
        } else if value < 1_000_000 {
            return String(format: "%.1f KB/s", value / 1_000.0)
        } else if value < 1_000_000_000 {
            return String(format: "%.1f MB/s", value / 1_000_000.0)
        } else {
            return String(format: "%.2f GB/s", value / 1_000_000_000.0)
        }
    }

    static func formatCompactMenuBarRate(_ bytesPerSecond: UInt64) -> String {
        let value = Double(bytesPerSecond)
        if value < 1_024 {
            return "0K"
        } else if value < 1_000_000 {
            return String(format: "%.0fK", value / 1_000.0)
        } else if value < 10_000_000 {
            return String(format: "%.1fM", value / 1_000_000.0)
        } else if value < 1_000_000_000 {
            return String(format: "%.0fM", value / 1_000_000.0)
        } else {
            return String(format: "%.1fG", value / 1_000_000_000.0)
        }
    }

    static func formatTotalBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .binary)
    }
}
