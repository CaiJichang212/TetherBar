import SharedIPC
import SwiftUI

struct MenuBarWarningBannerView: View {
    let warnings: [DiagnosticWarning]
    let errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let errorMessage, !errorMessage.isEmpty {
                warningItem(message: errorMessage, suggestion: nil)
            }
            ForEach(warnings) { warning in
                warningItem(message: warning.message, suggestion: warning.suggestion)
            }
        }
    }

    private func warningItem(message: String, suggestion: String?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.top, 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                if let suggestion, !suggestion.isEmpty {
                    Text(suggestion)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(.orange.opacity(0.28), lineWidth: 1)
        }
    }
}
