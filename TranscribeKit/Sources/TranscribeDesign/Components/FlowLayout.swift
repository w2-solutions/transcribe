import SwiftUI

/// Lays views out left to right and wraps to a new line when they run out of room, so large Dynamic Type sizes never
/// clip a row of chips (speakers, tags, saved voices). Items on a line are centred vertically; an item wider than the
/// line is offered the line's width (a long chip truncates instead of overflowing). Replaces the app's
/// `ChipFlowLayout` and the Name Speaker sheet's `FlowLayout`.
public struct FlowLayout: Layout {
    public var spacing: CGFloat
    public var lineSpacing: CGFloat

    public init(spacing: CGFloat = 8, lineSpacing: CGFloat = 8) {
        self.spacing = spacing; self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(Swift.max(0, lines.count - 1))
        return CGSize(width: proposal.width.map { Swift.min($0, width) } ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Line] {
        var lines: [Line] = []
        var current = Line()
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                // Too wide for a line: ask again at the line's width so the item can wrap or truncate to fit.
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
                size.width = Swift.min(size.width, width)
            }
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.items.isEmpty {
                lines.append(current)
                current = Line()
            }
            current.width = current.items.isEmpty ? size.width : current.width + spacing + size.width
            current.height = Swift.max(current.height, size.height)
            current.items.append((index, size))
        }
        if !current.items.isEmpty { lines.append(current) }
        return lines
    }
}

#Preview("Flow layout") {
    FlowLayout(spacing: 6, lineSpacing: 6) {
        ForEach(["Liam", "Karan", "Speaker 3", "Speaker 4", "Priya", "Someone with a long name"], id: \.self) {
            SpeakerChip(name: $0, slot: $0.count, style: .filled, size: .compact)
        }
    }
    .frame(width: 240)
    .padding()
    .screenBackground()
}
