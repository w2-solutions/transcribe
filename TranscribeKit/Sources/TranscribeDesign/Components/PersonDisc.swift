import SwiftUI
import TranscribeCore

/// A person as a small round disc with their initial (redesign of 2026-12-16; boards Main, A2-Mac, P-iPhone-People,
/// SH-iPhone-ShareSheet): the people stack on a timeline row (24 pt, Mac 18), a shared row's sender (22, Mac 18), the
/// share sheet's rows (32) and People's rows (40).
///
/// | Look | When | Fill | Edge | Initial |
/// |---|---|---|---|---|
/// | named | `initial` and `slot` set | the slot's avatar disc (`SpeakerPalette.avatarDisc`) | an optional `ring` | the slot's text colour |
/// | unnamed | `initial` nil | `DS.Colour.surface` | 1.5 pt dashed [3, 2] in the slot's text colour | "?" in that colour |
/// | neutral | `slot` nil | `DS.Colour.neutralDisc` | an optional `ring` | secondary |
///
/// An unnamed or suggested voice is a finished state drawn in its own slot colour (CLAUDE.md "Design tokens"), never
/// amber. The disc is decoration: it is hidden from VoiceOver, and the caller's text names the person.
public struct PersonDisc: View {
    let initial: String?
    let slot: Int?
    let diameter: CGFloat
    let ringWidth: CGFloat
    let ringColour: Color

    /// - Parameters:
    ///   - initial: the person's initial ("K"); nil draws the dashed "?" of an unnamed or suggested voice.
    ///   - slot: the person's colour slot (`VoiceProfile.colourSlot`, a speaker's slot); nil draws a neutral grey disc
    ///     (someone with no voice colour, such as a person you share with who is not linked to a voice).
    ///   - diameter: 24 on a timeline row, 22 for a shared row's sender, 32 on the share sheet, 40 in People.
    ///   - ringWidth: a ring in `ringColour` drawn inside the edge, which separates overlapping discs (the people
    ///     stack: 2 on the iPhone, 1.5 on the Mac). 0 for none. Never drawn on an unnamed disc, whose dashes are its edge.
    ///   - ringColour: the colour behind the disc (`DS.Colour.surface` on a card).
    public init(initial: String?, slot: Int?, diameter: CGFloat = 24, ringWidth: CGFloat = 0,
                ringColour: Color = DS.Colour.surface) {
        self.initial = initial; self.slot = slot; self.diameter = diameter; self.ringWidth = ringWidth
        self.ringColour = ringColour
    }

    /// The initial's point size for a disc: 10 up to 18 pt, 11 up to 24, 14 up to 32, then 40 % of the diameter
    /// (16 at 40), bold, as on the boards.
    static func initialSize(diameter: CGFloat) -> CGFloat {
        if diameter <= 18 { return 10 }
        if diameter <= 24 { return 11 }
        if diameter <= 32 { return 14 }
        return (diameter * 0.4).rounded()
    }

    /// The letter drawn: the first character of `initial`, upper-cased; "?" for an unnamed voice.
    static func letter(_ initial: String?) -> String {
        guard let initial, let first = initial.trimmingCharacters(in: .whitespacesAndNewlines).first else { return "?" }
        return String(first).uppercased()
    }

    private var textColour: Color {
        guard let slot else { return DS.Colour.secondary }
        return SpeakerPalette.colour(slot: slot).text
    }

    public var body: some View {
        ZStack {
            if initial == nil {
                Circle().fill(DS.Colour.surface)
                Circle().strokeBorder(textColour, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            } else {
                Circle().fill(slot.map { SpeakerPalette.avatarDisc(slot: $0) } ?? DS.Colour.neutralDisc)
                if ringWidth > 0 {
                    Circle().strokeBorder(ringColour, lineWidth: ringWidth)
                }
            }
            Text(Self.letter(initial))
                .font(.system(size: Self.initialSize(diameter: diameter), weight: .bold))
                .foregroundStyle(textColour)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

#Preview("Person discs") {
    VStack(alignment: .leading, spacing: 18) {
        HStack(spacing: 10) {
            PersonDisc(initial: "L", slot: 3)
            PersonDisc(initial: "K", slot: 0)
            PersonDisc(initial: nil, slot: 2)
            PersonDisc(initial: "S", slot: 1, diameter: 22)
            PersonDisc(initial: "D", slot: nil, diameter: 32)
        }
        HStack(spacing: 10) {
            PersonDisc(initial: "P", slot: 2, diameter: 40)
            PersonDisc(initial: nil, slot: 2, diameter: 40)
            PersonDisc(initial: "Mei", slot: 6, diameter: 40)
        }
    }
    .padding(24)
    .background(DS.Colour.surface)
    .padding()
    .screenBackground()
}
