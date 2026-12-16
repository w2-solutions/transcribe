import SwiftUI

/// The people stack on a timeline row (redesign of 2026-12-16, `home-timeline.md` "A row"; boards Main and A2-Mac):
/// discs overlapping left to right, each later disc over the one before. A named person is their slot's tinted disc
/// with their initial in the colour's dark shade, ringed in the card's colour so the overlap reads; an unnamed or
/// suggested voice is a dashed disc in its slot colour with "?". At most 3 discs and no "+N" disc: the people line
/// beside it says how many ("Karan, Liam and 2 others").
///
/// iPhone: 24 pt discs overlapping by 8 with a 2 pt ring. Mac: 18 pt overlapping by 6 with a 1.5 pt ring. Hidden from
/// VoiceOver (the people line carries the names); the caller sets `AX.Home.rowPeople` on the line or the pair.
public struct PeopleStack: View {
    public struct Disc: Identifiable, Equatable, Sendable {
        public var id: String
        /// The person's initial; nil draws "?" (an unnamed or suggested voice).
        public var initial: String?
        public var slot: Int
        public init(id: String, initial: String?, slot: Int) {
            self.id = id; self.initial = initial; self.slot = slot
        }
    }

    public static let maxDiscs = 3

    #if os(macOS)
    public static let defaultDiameter: CGFloat = 18
    static let defaultRing: CGFloat = 1.5
    #else
    public static let defaultDiameter: CGFloat = 24
    static let defaultRing: CGFloat = 2
    #endif

    let discs: [Disc]
    let diameter: CGFloat
    let ringColour: Color

    /// - Parameters:
    ///   - discs: the people in order of speaking time; only the first `maxDiscs` are drawn.
    ///   - diameter: 24 on the iPhone, 18 on the Mac; the overlap is a third of it.
    ///   - ringColour: what is behind the stack (`DS.Colour.surface` on the iPhone's card; on the Mac, whose rows have
    ///     no fill, the ground or the selected row's tint).
    public init(discs: [Disc], diameter: CGFloat = PeopleStack.defaultDiameter,
                ringColour: Color = PeopleStack.defaultRingColour) {
        self.discs = discs; self.diameter = diameter; self.ringColour = ringColour
    }

    #if os(macOS)
    public static let defaultRingColour: Color = DS.Colour.ground
    #else
    public static let defaultRingColour: Color = DS.Colour.surface
    #endif

    /// The discs drawn: the first three.
    public static func visible(_ discs: [Disc]) -> [Disc] { Array(discs.prefix(maxDiscs)) }

    /// How far each disc sits over the one before: a third of the diameter (8 at 24, 6 at 18).
    static func overlap(diameter: CGFloat) -> CGFloat { (diameter / 3).rounded() }

    public var body: some View {
        HStack(spacing: -Self.overlap(diameter: diameter)) {
            ForEach(Self.visible(discs)) { disc in
                PersonDisc(initial: disc.initial, slot: disc.slot, diameter: diameter,
                           ringWidth: diameter * Self.defaultRing / Self.defaultDiameter, ringColour: ringColour)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview("People stacks") {
    VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
            PeopleStack(discs: [.init(id: "l", initial: "L", slot: 3), .init(id: "s2", initial: nil, slot: 2)])
            Text("Liam and 1 other").font(.footnote)
        }
        HStack(spacing: 8) {
            PeopleStack(discs: [.init(id: "k", initial: "K", slot: 0), .init(id: "l", initial: "L", slot: 3)])
            Text("Karan and Liam").font(.footnote)
        }
        HStack(spacing: 8) {
            PeopleStack(discs: [.init(id: "k", initial: "K", slot: 0), .init(id: "l", initial: "L", slot: 3),
                                .init(id: "p", initial: "P", slot: 2), .init(id: "m", initial: "M", slot: 5)])
            Text("Karan, Liam and 2 others").font(.footnote)
        }
    }
    .padding(16)
    .surfaceCard()
    .padding()
    .screenBackground()
}
