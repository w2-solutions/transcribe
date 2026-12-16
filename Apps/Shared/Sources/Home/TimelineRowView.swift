import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// One timeline row (redesign of 2026-12-16; board Main; `home-timeline.md` "A row"): the rail (time, space name), then
/// the title, the preview, the people and tags; a shared row names its sender.
///
/// SKELETON (workstream 0.3; tranche 2.1 owns it): the rail and the title. Its accessibility value is `recording` or
/// `shared`.
struct TimelineRowView: View {
    let row: TimelineRow
    /// The row's place in the timeline, counted from 0 across sections: `AX.Home.row(index)`.
    let index: Int

    init(row: TimelineRow, index: Int) {
        self.row = row
        self.index = index
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            TimelineRail(time: row.time, spaceName: row.spaceName)
            Text(row.item.title)
                .font(.headline)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityIdentifier(AX.Home.rowTitle(index))
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Home.row(index))
        .accessibilityValue(row.item.isShared ? "shared" : "recording")
    }
}
