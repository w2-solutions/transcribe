import SwiftUI

/// Gives its one subview the size it is drawn at, whatever it is offered: its ideal width, and its height at that
/// width. For a window sized from its content (the Mac dictation HUD). `.fixedSize()` reports the ideal height
/// instead, and for text that a frame then wraps at a narrower width that is the height of one line: the HUD's panel
/// was sized for one line of live text while the capsule drew two, and its bottom was cut off.
public struct NaturalSizeLayout: Layout {
    public init() {}

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let width = content.sizeThatFits(.unspecified).width
        return CGSize(width: width, height: content.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
