import SwiftUI

/// The people stack on a timeline row (redesign of 2026-12-16, `home-timeline.md` "A row"; board Main): 24 pt discs
/// overlapping by 8, a named person filled in a tint of their colour with their initial, an unnamed or suggested voice
/// dashed in its slot colour with "?"; at most 3.
///
/// SKELETON (workstream 0.3): tranche 1.10 draws it as the board does.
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
    let discs: [Disc]

    public init(discs: [Disc]) { self.discs = discs }

    public var body: some View {
        HStack(spacing: -8) {
            ForEach(Array(discs.prefix(Self.maxDiscs))) { disc in
                ZStack {
                    if disc.initial == nil {
                        Circle().strokeBorder(SpeakerPalette.mark(slot: disc.slot),
                                              style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    } else {
                        Circle().fill(SpeakerPalette.mark(slot: disc.slot).opacity(0.2))
                    }
                    Text(disc.initial ?? "?")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(SpeakerPalette.mark(slot: disc.slot))
                }
                .frame(width: 24, height: 24)
            }
        }
        .accessibilityHidden(true)
    }
}
