import SwiftUI

/// A timeline row's gutter (redesign of 2026-12-16, `home-timeline.md` "A row"; board Main): the time, the space name
/// under it (All only, own recordings only), and a 2 pt line joining the rows. 58 wide.
///
/// SKELETON (workstream 0.3): tranche 1.10 draws it as the board does. (Not called `TimelineRow`: that name is
/// TranscribeKit's row model.)
public struct TimelineRail: View {
    let time: String
    let spaceName: String?

    public init(time: String, spaceName: String? = nil) {
        self.time = time; self.spaceName = spaceName
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(time)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(DS.Colour.secondary)
            if let spaceName {
                Text(spaceName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Colour.secondary)
            }
            Rectangle()
                .fill(DS.Colour.ink.opacity(0.10))
                .frame(width: 2)
                .frame(maxHeight: .infinity)
        }
        .frame(width: 58, alignment: .leading)
    }
}
