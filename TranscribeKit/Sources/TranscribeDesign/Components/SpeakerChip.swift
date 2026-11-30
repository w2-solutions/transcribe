import SwiftUI

/// A speaker in a transcript's speakers line (and the Name Speaker sheet). The slot colour carries the person's
/// identity from "Speaker 2" to "Karan"; nobody is ever amber (an unnamed voice is a finished state, not a warning).
///
/// | Style | Fill | Outline | Text |
/// |---|---|---|---|
/// | filled (named) | slot fill | none | slot text |
/// | autoLabelled | slot fill | none | slot text, then a 9 pt `checkmark` in `secondary` inside the capsule |
/// | suggested | clear | 1 pt dashed [3,2] slot colour | slot text, "Karan?" |
/// | unnamed | clear | 1 pt dashed [3,2] slot colour at 45% (dark 70%, Increase Contrast 100%) | `secondary` |
///
/// Every style leads with the slot dot; 13 pt semibold; padding 0/10/0/8; 26 (compact) or 28 (regular) tall.
public struct SpeakerChip: View {
    public enum Style: Sendable { case filled, autoLabelled, unnamed, suggested }
    public enum Size: Sendable { case compact, regular }       // 26 / 28 tall
    let name: String
    let slot: Int
    let style: Style
    let size: Size

    private let a11y = DesignAccessibility()
    @Environment(\.colorScheme) private var colorScheme

    public init(name: String, slot: Int, style: Style, size: Size = .regular) {
        self.name = name; self.slot = slot; self.style = style; self.size = size
    }

    /// The old badge and pencil are gone (no accent badge, no pencils); both parameters are ignored until the last
    /// call sites move to the plain initialiser.
    @available(*, deprecated, message: "Use .autoLabelled for a recognised speaker; unnamed chips have no pencil.")
    public init(name: String, slot: Int, style: Style, size: Size = .regular, recognisedBadge: Bool, showsPencil: Bool) {
        self.init(name: name, slot: slot, style: style, size: size)
    }

    private var palette: SpeakerColour { SpeakerPalette.colour(slot: slot) }
    private var textColor: Color { style == .unnamed ? DS.Colour.secondary : palette.text }
    private var height: CGFloat { size == .compact ? DS.Size.chipCompact : DS.Size.chipRegular }
    /// Grows the capsule with Dynamic Type (the minimum height stays 26 / 28 at the default size).
    @ScaledMetric(relativeTo: .footnote) private var verticalPadding: CGFloat = 3

    public var body: some View {
        HStack(spacing: 6) {
            SpeakerDot(slot: slot)
            Text(style == .suggested ? "\(name)?" : name)
                .font(DS.Typo.chip)
                .foregroundStyle(textColor)
                .lineLimit(1)
                .truncationMode(.tail)
            if style == .autoLabelled {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DS.Colour.secondary)
                    .padding(.leading, -2)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, verticalPadding)
        .frame(minHeight: height)
        .background { capsule }
        // Ideal width when there is room; a long name truncates instead of pushing past its row.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style == .suggested ? "\(name)?" : name)
        .modifier(OptionalHint(hint: hint))
    }

    private var hint: String? {
        switch style {
        case .autoLabelled: "Recognised automatically. Opens voice profile."
        case .unnamed: "Not named yet. Name this speaker."
        case .filled, .suggested: nil
        }
    }

    /// 45% on the light ground; the slot dots are dark, so 70% on the dark ground keeps the dashes visible.
    private var unnamedOutlineOpacity: Double {
        a11y.increaseContrast ? 1 : (colorScheme == .dark ? 0.7 : 0.45)
    }

    @ViewBuilder private var capsule: some View {
        let dash = StrokeStyle(lineWidth: 1, dash: [3, 2])
        switch style {
        case .filled, .autoLabelled: Capsule(style: .continuous).fill(palette.fill)
        case .unnamed:
            Capsule(style: .continuous).strokeBorder(palette.dot.opacity(unnamedOutlineOpacity), style: dash)
        case .suggested: Capsule(style: .continuous).strokeBorder(palette.dot, style: dash)
        }
    }
}

private struct OptionalHint: ViewModifier {
    let hint: String?
    func body(content: Content) -> some View {
        if let hint { content.accessibilityHint(hint) } else { content }
    }
}

#Preview("Speaker chips") {
    VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 6) {
            SpeakerChip(name: "Liam", slot: 0, style: .filled, size: .compact)
            SpeakerChip(name: "Karan", slot: 1, style: .autoLabelled, size: .compact)
            SpeakerChip(name: "Karan", slot: 1, style: .suggested, size: .compact)
            SpeakerChip(name: "Speaker 3", slot: 2, style: .unnamed, size: .compact)
        }
        HStack(spacing: 6) {
            SpeakerChip(name: "Liam", slot: 0, style: .filled)
            SpeakerChip(name: "Speaker 2", slot: 1, style: .unnamed)
        }
        SpeakerChip(name: "Speaker 3", slot: 2, style: .unnamed).designAccessibility(increaseContrast: true)
    }
    .padding()
    .screenBackground()
}
