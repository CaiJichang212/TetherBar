enum SettingsTab: Hashable, Sendable {
    case general
    case details
    case advanced

    var windowTitle: String {
        switch self {
        case .general:
            return "通用"
        case .details:
            return "连接详情"
        case .advanced:
            return "高级"
        }
    }
}
