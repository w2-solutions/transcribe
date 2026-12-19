import SwiftUI

/// A timeline row's gutter (redesign of 2026-12-16, `home-timeline.md` "A row"; boards Main and A2-Mac), left of the
/// row's card: the time ("2:24 pm", 12 pt tabular, secondary), the space name under it (11 pt semibold, secondary;
/// All only, own recordings only: the caller passes nil otherwise), and on the iPhone a 2 pt line in 10 % ink that
/// runs down to the next row. (Not called `TimelineRow`: that name is TranscribeKit's row model.)
///
/// iPhone: 58 wide (growing with Dynamic Type), the time 16 pt down so it lines up with the card's title, the line 20
/// in. Mac: 70 wide, 11 pt down, the time on one line ("Wed 12:30 pm" shrinks a little), no
/// joining line.
///
/// The line fills the row's height, so put the rail and the card in an `HStack(alignment: .top)` and give that stack
/// `.fixedSize(horizontal: false, vertical: true)`: the stack then takes the card's height and offers it to the rail.
public struct TimelineRail: View {
    let time: String
    let spaceName: String?
    let showsLine: Bool
    let timeID: String?
    let spaceID: String?

    #if os(macOS)
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 70
    private static let timeLines = 1
    private static let top: CGFloat = 11
    private static let gap: CGFloat = 2
    public static let showsLineByDefault = false
    #else
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 58
    private static let timeLines = 2
    private static let top: CGFloat = 16
    private static let gap: CGFloat = 6
    public static let showsLineByDefault = true
    #endif

    /// - Parameters:
    ///   - time: the row's time as `TimelineRow.time` gives it ("2:24 pm", "Wed 2:24 pm", "16 Dec").
    ///   - spaceName: the recording's space, only under All and only for the user's own recordings.
    ///   - showsLine: the joining line (on by default on the iPhone, off on the Mac).
    ///   - timeID: an accessibility id for the time.
    ///   - spaceID: an accessibility id for the space name (`AX.Home.rowSpace(i)`).
    public init(time: String, spaceName: String? = nil, showsLine: Bool = TimelineRail.showsLineByDefault,
                timeID: String? = nil, spaceID: String? = nil) {
        self.time = time; self.spaceName = spaceName; self.showsLine = showsLine
        self.timeID = timeID; self.spaceID = spaceID
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            Text(time)
                .scaledFont(size: 12, relativeTo: .caption)
                .monospacedDigit()
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(Self.timeLines)
                .minimumScaleFactor(Self.timeLines == 1 ? 0.85 : 1)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(OptionalAccessibilityID(id: timeID))
            if let spaceName {
                // One line: a long single word ("Renovation") broke mid-word over two. It shrinks a little, then
                // ends in "…".
                Text(spaceName)
                    .scaledFont(size: 11, weight: .semibold, relativeTo: .caption2)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.tail)
                    .accessibilityLabel("Space, \(spaceName)")
                    .modifier(OptionalAccessibilityID(id: spaceID))
            }
            if showsLine {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(DS.Colour.rail)
                    .frame(width: 2)
                    .frame(minHeight: 8, maxHeight: .infinity)
                    .padding(.leading, 20)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, Self.top)
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Sets an accessibility identifier when there is one (the redesign's components take their ids as parameters).
struct OptionalAccessibilityID: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

#Preview("Timeline rail") {
    VStack(spacing: 10) {
        ForEach(["2:24 pm", "Wed 11:05 am"], id: \.self) { time in
            HStack(alignment: .top, spacing: 0) {
                TimelineRail(time: time, spaceName: "Personal")
                VStack(alignment: .leading, spacing: 8) {
                    Text("Physio appointment").font(.headline)
                    Text("The knee is tracking well. Add the single-leg work twice a week and book a review in a month.")
                        .font(.subheadline).foregroundStyle(DS.Colour.secondary).lineLimit(2)
                }
                .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceCard(radius: DS.Radius.timelineRow)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
    .padding(16)
    .screenBackground()
}
