import SwiftUI

/// The card of a timeline row, right of its `TimelineRail` (redesign of 2026-12-16, `home-timeline.md` "A row"; boards
/// Main and A2-Mac). It stacks the caller's lines (title and duration, preview, people and tags, the inline ask) 8 pt
/// apart (Mac 5).
///
/// | Style | iPhone | Mac |
/// |---|---|---|
/// | `.filled` (the user's own recording) | `DS.Colour.surface`, radius 20, padding 14/16, soft shadow | no fill, radius 12, padding 10/12; white in an accent outline when selected |
/// | `.outlined` (a shared copy) | no fill, 1.5 pt `sharedOutline` border, radius 20, no shadow | the same border, radius 12, 4 pt apart from its neighbours |
///
/// Content sits on a plain surface, never glass. The caller makes it a button or a navigation link.
public struct TimelineCard<Content: View>: View {
    public enum Style: Sendable, Equatable { case filled, outlined }

    let style: Style
    let isSelected: Bool
    let content: Content

    /// - Parameters:
    ///   - style: `.filled` for the user's own recording, `.outlined` for a copy someone shared.
    ///   - isSelected: the Mac's selected row (the transcript on the right shows it); ignored on the iPhone.
    public init(style: Style = .filled, isSelected: Bool = false, @ViewBuilder content: () -> Content) {
        self.style = style; self.isSelected = isSelected; self.content = content()
    }

    #if os(macOS)
    private static var spacing: CGFloat { 5 }
    private static var insets: EdgeInsets { EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12) }
    #else
    private static var spacing: CGFloat { 8 }
    private static var insets: EdgeInsets { EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16) }
    #endif

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.timelineRow, style: .continuous)
        VStack(alignment: .leading, spacing: Self.spacing) {
            content
        }
        .padding(Self.insets)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { cardBackground(shape) }
        .contentShape(shape)
        #if os(macOS)
        .padding(.vertical, style == .outlined ? 4 : 0)
        #endif
    }

    @ViewBuilder
    private func cardBackground(_ shape: RoundedRectangle) -> some View {
        switch style {
        case .outlined:
            if isSelectedOnMac {
                selectedOnMac(shape)
            } else {
                shape.strokeBorder(DS.Colour.sharedOutline, lineWidth: 1.5)
            }
        case .filled:
            #if os(macOS)
            if isSelected { selectedOnMac(shape) }
            #else
            shape.fill(DS.Colour.surface)
                .shadow(color: DS.Colour.shadow.opacity(0.06), radius: 5, x: 0, y: 2)
            #endif
        }
    }

    /// The Mac's chosen row (board Main): a white card in an accent outline.
    private func selectedOnMac(_ shape: RoundedRectangle) -> some View {
        shape.fill(DS.Colour.surface)
            .overlay { shape.strokeBorder(DS.Colour.accent, lineWidth: 1.5) }
    }

    private var isSelectedOnMac: Bool {
        #if os(macOS)
        isSelected
        #else
        false
        #endif
    }
}

/// The 8 pt accent dot of a recording with a result not yet seen (Mac 6 pt), labelled "New". The one use of the
/// accent on a row besides the "Yes" of the inline ask.
public struct UnseenDot: View {
    let id: String?

    public init(id: String? = nil) { self.id = id }

    #if os(macOS)
    private static let diameter: CGFloat = 6
    #else
    private static let diameter: CGFloat = 8
    #endif

    public var body: some View {
        Circle()
            .fill(DS.Colour.accent)
            .frame(width: Self.diameter, height: Self.diameter)
            .accessibilityElement()
            .accessibilityLabel("New")
            .modifier(OptionalAccessibilityID(id: id))
    }
}

#Preview("Timeline cards") {
    VStack(spacing: 10) {
        TimelineCard {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(spacing: 7) {
                    UnseenDot()
                    Text("Physio appointment").font(.headline).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("27 min").font(.footnote).monospacedDigit().foregroundStyle(DS.Colour.secondary)
            }
            Text("The knee is tracking well. Add the single-leg work twice a week and book a review in a month.")
                .font(.subheadline).foregroundStyle(DS.Colour.secondary).lineLimit(2)
            HStack(spacing: 8) {
                PeopleStack(discs: [.init(id: "l", initial: "L", slot: 3), .init(id: "u", initial: nil, slot: 2)])
                Text("Liam and 1 other").font(.footnote)
                Spacer(minLength: 0)
                TagChip(emoji: "🩺", title: "Health")
            }
            InlineAskBar(question: "Is this Priya?", onNo: {}, onYes: {})
        }
        TimelineCard(style: .outlined) {
            HStack(spacing: 7) {
                PersonDisc(initial: "S", slot: 1, diameter: 22)
                Text("From Sam").font(.footnote.weight(.semibold))
                    .foregroundStyle(SpeakerPalette.colour(slot: 1).text)
                Spacer(minLength: 0)
                UnseenDot()
            }
            Text("Quote for the deck").font(.headline)
            Text("Sam prices the hardwood option against composite and recommends composite for the stairs.")
                .font(.subheadline).foregroundStyle(DS.Colour.secondary).lineLimit(2)
        }
    }
    .padding(16)
    .screenBackground()
}
