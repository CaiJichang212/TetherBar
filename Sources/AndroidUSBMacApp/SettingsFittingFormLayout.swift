import SwiftUI

struct SettingsFittingFormLayout: Layout {
    static let windowWidth: CGFloat = 500
    static let detailsViewportHeight: CGFloat = 500
    static let maxFittingHeight: CGFloat = 620

    var width: CGFloat = Self.windowWidth
    var maxHeight: CGFloat = Self.maxFittingHeight

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else {
            return CGSize(width: width, height: 0)
        }
        let ideal = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: min(ceil(ideal.height), maxHeight))
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}
