import SwiftUI

public struct FilterChip: View {
    /// regular: 36 tall, padding 16 (14 with dot), 14 pt (semibold when selected, else medium).
    /// compact (the Library chip bar): 32 tall, padding 12, 14 pt medium, a 44 pt touch area on the iPhone.
    /// Selected: ink fill, `onInk` text. Unselected: `neutralFill`, ink text, no stroke.
    public enum Size: Sendable { case regular, compact }

    let title: String
    let isSelected: Bool
    let dotColor: Color?
    let size: Size
    let action: () -> Void

    public init(title: String, isSelected: Bool, dotColor: Color? = nil, size: Size = .regular,
                action: @escaping () -> Void) {
        self.title = title; self.isSelected = isSelected; self.dotColor = dotColor; self.size = size
        self.action = action
    }

    private var height: CGFloat { size == .compact ? 32 : 36 }
    private var padding: CGFloat { size == .compact ? 12 : (dotColor == nil ? 16 : 14) }
    private var weight: Font.Weight { size == .regular && isSelected ? .semibold : .medium }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dotColor { Circle().fill(dotColor).frame(width: 8, height: 8) }
                Text(title)
                    .scaledFont(size: 14, weight: weight, relativeTo: .subheadline)
                    .foregroundStyle(isSelected ? DS.Colour.onInk : DS.Colour.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, padding)
            // At the largest text sizes the capsule grows with its text instead of pinching it.
            .padding(.vertical, 4)
            .frame(minHeight: height)
            .background {
                Capsule(style: .continuous).fill(isSelected ? DS.Colour.ink : DS.Colour.neutralFill)
            }
            .contentShape(VerticalHitShape(outset: hitOutset))
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The compact chip's touch area reaches 44 pt tall on the iPhone (the chips sit 8 apart, so only vertically).
    private var hitOutset: CGFloat {
        #if os(iOS)
        size == .compact ? (DS.Space.hit - height) / 2 : 0
        #else
        0
        #endif
    }
}

/// The chip's rectangle grown vertically by `outset`.
private struct VerticalHitShape: Shape {
    let outset: CGFloat
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: 0, dy: -outset)) }
}

#Preview("Filter chips") {
    VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
            FilterChip(title: "All", isSelected: true) {}
            FilterChip(title: "Favourites", isSelected: false) {}
            FilterChip(title: "Work", isSelected: false) {}
        }
        HStack(spacing: 8) {
            FilterChip(title: "All", isSelected: true, size: .compact) {}
            FilterChip(title: "Favourites", isSelected: false, size: .compact) {}
            FilterChip(title: "Ideas", isSelected: false, size: .compact) {}
            FilterChip(title: "Work", isSelected: false, size: .compact) {}
        }
    }
    .padding()
    .screenBackground()
}
