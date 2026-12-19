import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// One timeline row (redesign of 2026-12-16; board Main; `home-timeline.md` "A row"): the rail (time, space name),
/// then the card: the unseen dot, the title and the duration; the preview; the people stack and line with the primary
/// tag; the inline ask. A shared copy's card is outlined and starts with its sender ("From Sam"), with no people or
/// tags. While an own recording is being captured, processed, waiting or has failed, line 3 shows that status in
/// the old `RecordingRow`'s words (deleted at the swap of 2026-12-16), read live from the recording and the processing monitor (`LibraryRowStatus.make`).
///
/// VoiceOver reads the card as one element (`TimelineRow.accessibilitySummary`, with who an own recording is shared
/// with, id `home.row.<i>.status`, value the status as the old card's: new | ready | processing | waiting | failed |
/// recording, or `shared`), then the overview when there is one (an own recording's or the sender's, id
/// `home.row.<i>.preview`), then the ask's buttons. An unseen row, own or shared, wraps the summary in
/// `home.row.<i>.unseen`.
///
/// What it shows is worked out once per rebuild of the list (`HomeTimelineEntry`: the chip, VoiceOver's summary and
/// whether the preview is an overview), so its body only lays it out and reads the live status (smooth scrolling,
/// 2026-12-17; `home-scroll.md`).
///
/// Glass build of 2026-12-19 (board P-Home; `iphone-glass.md`): on the iPhone the rail is gone and the card fills the
/// row's width; its first line is the time, the length and the space ("2:24 pm · 27 min · Personal", the space still
/// `home.row.<i>.space`), so the title line no longer ends with the length. The Mac keeps the rail.
struct TimelineRowView: View {
    let row: TimelineRow
    /// The row's place in the timeline, counted from 0 across sections: `AX.Home.row(index)`.
    let index: Int
    private let recording: Recording?
    private let chip: HomeTimelineChip?
    /// `row.accessibilitySummary(tagNames:sharedWith:)`, worked out once.
    private let summary: String
    /// The preview is an overview (`HomeTimelineEntry.hasOverview`).
    private let hasOverview: Bool
    private let showsLine: Bool
    private let isSelected: Bool
    private let onOpen: (() -> Void)?
    private let onAsk: ((RowAsk, RowAsk.Answer) -> Void)?
    private let accessibilityActions: [RowAccessibilityAction]

    @Environment(AppEnvironment.self) private var env

    /// A row with no live recording and no actions (previews, the skeleton's callers).
    init(row: TimelineRow, index: Int) {
        let overview: Bool
        if case .shared(let item, _) = row.item { overview = item.previewIsOverview } else { overview = false }
        self.init(row: row, index: index, recording: nil, summary: row.accessibilitySummary(), hasOverview: overview)
    }

    /// - Parameters:
    ///   - recording: the own recording the row shows, read live for its status; nil for a shared copy.
    ///   - chip: the primary tag (`row.primaryTagID` resolved); "+N" follows from `row.moreTagCount`.
    ///   - summary: what VoiceOver reads for the card (`HomeTimelineEntry.accessibilitySummary`); the live status
    ///     follows it.
    ///   - hasOverview: the preview is an overview, read as its own element.
    ///   - showsLine: the rail's line (off for the last row of the list).
    ///   - isSelected: the row whose transcript the Mac's right pane shows.
    ///   - onOpen: a tap on the card.
    ///   - onAsk: the inline ask's Yes or No.
    ///   - accessibilityActions: the row menu's actions as VoiceOver custom actions (text only).
    init(row: TimelineRow, index: Int, recording: Recording?, chip: HomeTimelineChip? = nil, summary: String,
         hasOverview: Bool, showsLine: Bool = TimelineRail.showsLineByDefault, isSelected: Bool = false,
         onOpen: (() -> Void)? = nil, onAsk: ((RowAsk, RowAsk.Answer) -> Void)? = nil,
         accessibilityActions: [RowAccessibilityAction] = []) {
        self.row = row
        self.index = index
        self.recording = recording
        self.chip = chip
        self.summary = summary
        self.hasOverview = hasOverview
        self.showsLine = showsLine
        self.isSelected = isSelected
        self.onOpen = onOpen
        self.onAsk = onAsk
        self.accessibilityActions = accessibilityActions
    }

    var body: some View {
        let status = liveStatus
        layout(status)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
        .onTapGesture { onOpen?() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Home.row(index))
        .accessibilityValue(row.kind)
    }

    /// iPhone: the card alone, starting with its meta line. Mac: the rail (time, space name), then the card.
    @ViewBuilder private func layout(_ status: LibraryRowStatus?) -> some View {
        #if os(iOS)
        TimelineCard(style: row.item.isShared ? .outlined : .filled, isSelected: isSelected) {
            metaLine(status)
            card(status)
        }
        #else
        HStack(alignment: .top, spacing: 8) {
            TimelineRail(time: row.time, spaceName: row.spaceName, showsLine: showsLine,
                         spaceID: row.spaceName == nil ? nil : AX.Home.rowSpace(index))
            TimelineCard(style: row.item.isShared ? .outlined : .filled, isSelected: isSelected) {
                card(status)
            }
        }
        #endif
    }

    /// "2:24 pm · 27 min · Personal": the time, the length (not while it is still being recorded) and, under All, the
    /// space of the user's own recording. Only the space is read by VoiceOver here ("Space, Personal", as the rail's):
    /// the card's summary already says the time and the length.
    private func metaLine(_ status: LibraryRowStatus?) -> some View {
        var words = row.time
        if !row.duration.isEmpty, status != .recording { words += " · " + row.duration }
        return HStack(spacing: 0) {
            Text(verbatim: row.spaceName == nil ? words : words + " · ")
                .scaledFont(size: 12, relativeTo: .caption)
                .monospacedDigit()
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
                .accessibilityHidden(true)
            if let spaceName = row.spaceName {
                Text(verbatim: spaceName)
                    .scaledFont(size: 12, relativeTo: .caption)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityLabel("Space, \(spaceName)")
                    .accessibilityIdentifier(AX.Home.rowSpace(index))
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: The card

    @ViewBuilder private func card(_ status: LibraryRowStatus?) -> some View {
        if let sender = row.sender { senderLine(sender) }
        titleLine(status)
        if !row.preview.isEmpty { previewLine }
        if let status, status != .ready(isNew: false), status != .ready(isNew: true) {
            statusLine(status)
        } else if let pass = livePass {
            passLine(pass)
        } else if !row.people.isEmpty || chip != nil {
            peopleLine
        }
        if let ask = row.ask, status.map(Self.isReady) ?? true { askBar(ask) }
    }

    /// "From Sam" in the sender's colour, after a disc with their initial.
    private func senderLine(_ sender: TimelineSender) -> some View {
        HStack(spacing: 8) {
            PersonDisc(initial: sender.initial, slot: sender.slot, diameter: 22)
            Text(verbatim: sender.marker)
                .scaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(SpeakerPalette.colour(slot: sender.slot).text)
                .lineLimit(1)
            if row.isUnseen { UnseenDot() }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    private func titleLine(_ status: LibraryRowStatus?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if row.sender == nil, isUnseen(status) {
                UnseenDot()
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            Text(verbatim: row.title)
                .scaledFont(size: 17, weight: .semibold, relativeTo: .headline)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .accessibilityIdentifier(AX.Home.rowTitle(index))
            Spacer(minLength: 8)
            // The iPhone says the length on the card's meta line.
            #if os(macOS)
            if !row.duration.isEmpty, status != .recording {
                Text(verbatim: row.duration)
                    .scaledFont(size: 13, relativeTo: .footnote)
                    .monospacedDigit()
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
            }
            #endif
        }
        .overlay { summaryElement(status) }
    }

    /// The overview (when it is one) is its own VoiceOver element after the summary; the transcript's start and the
    /// placeholders are hidden (the status is the summary's value).
    @ViewBuilder private var previewLine: some View {
        let text = Text(verbatim: row.preview)
            .scaledFont(size: 15, relativeTo: .subheadline)
            .foregroundStyle(DS.Colour.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        if hasOverview {
            text
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(SummaryCopy.rowOverview(row.preview))
                .accessibilityIdentifier(AX.Home.rowPreview(index))
                .accessibilitySortPriority(0.5)
        } else {
            text.accessibilityHidden(true)
        }
    }

    /// The people stack and line, then the primary tag and "+N".
    private var peopleLine: some View {
        HStack(alignment: .center, spacing: 8) {
            if !row.people.isEmpty {
                PeopleStack(discs: discs, ringColour: DS.Colour.surface)
                peopleText
                    .scaledFont(size: 13, relativeTo: .footnote)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier(AX.Home.rowPeople(index))
            }
            Spacer(minLength: 8)
            if let chip {
                HStack(spacing: 4) {
                    TagChip(emoji: chip.emoji, title: chip.title, size: .row)
                    if row.moreTagCount > 0 {
                        Text(verbatim: "+\(row.moreTagCount)")
                            .scaledFont(size: 12, weight: .semibold, relativeTo: .caption)
                            .foregroundStyle(DS.Colour.secondary)
                    }
                }
                .accessibilityIdentifier(AX.Home.rowTags(index))
            }
        }
        .accessibilityHidden(true)
    }

    private var discs: [PeopleStack.Disc] {
        row.people.prefix(PeopleStack.maxDiscs).enumerated().map { i, person in
            PeopleStack.Disc(id: person.profileID?.uuidString ?? "voice.\(i)",
                             initial: person.isNamed ? person.initial : nil, slot: person.slot ?? i)
        }
    }

    /// Each named person in their colour's text shade; the joining words secondary (as the old `RecordingRow`'s line).
    private var peopleText: Text {
        row.peopleParts.reduce(Text(verbatim: "")) { line, part in
            switch part {
            case .person(let name, let slot, _):
                let name = Text(verbatim: name)
                    .foregroundStyle(slot.map { SpeakerPalette.colour(slot: $0).text } ?? DS.Colour.secondary)
                    .fontWeight(.medium)
                return Text("\(line)\(name)")
            case .text(let string):
                return Text("\(line)\(Text(verbatim: string))")
            }
        }
    }

    /// Recording, processing, waiting or failed, in the old `RecordingRow`'s words.
    @ViewBuilder private func statusLine(_ status: LibraryRowStatus) -> some View {
        HStack(spacing: 6) {
            switch status {
            case .recording:
                PulsingRecordDot(isPulsing: true)
                Text(LibraryRowStatus.recordingText)
                    .scaledFont(size: 13, weight: .medium, relativeTo: .footnote)
                    .foregroundStyle(Self.recordText)
            case .processing(let text, let fraction):
                HomeProgressRing(fraction: fraction).frame(width: 12, height: 12)
                metaText(text)
            case .waiting(let text):
                metaText(text)
            case .failed:
                Text(LibraryRowStatus.failedText)
                    .scaledFont(size: 13, relativeTo: .footnote)
                    .foregroundStyle(DS.Colour.destructive)
                    .lineLimit(1)
            case .ready:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    /// The AI pass running on a ready recording ("Picking tags…", `redo-pass.md`), in the processing line's place.
    private func passLine(_ pass: AIPass) -> some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
                .tint(DS.Colour.accent)
            metaText(pass.current.map(AIPassCopy.running) ?? AIPassCopy.queued)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pass.current.map(AIPassCopy.running) ?? AIPassCopy.queued)
        .accessibilityIdentifier(AX.Home.rowPass(index))
    }

    /// The AI pass on this own recording while it shows, nil otherwise.
    private var livePass: AIPass? {
        guard let recording, let pass = env.summaries?.passes[recording.id], pass.isShown,
              !pass.isFinished else { return nil }
        return pass
    }

    private func metaText(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 13, relativeTo: .footnote)
            .foregroundStyle(DS.Colour.secondary)
            .lineLimit(1)
    }

    /// "Is this Priya?" with No and Yes, under the bar's own hairline (a second divider here drew it twice, G3).
    /// The answer is the screen's (it shows the toast).
    @ViewBuilder private func askBar(_ ask: RowAsk) -> some View {
        InlineAskBar(question: ask.question, id: AX.Home.rowAsk(index), noID: AX.Home.rowAskNo(index),
                     yesID: AX.Home.rowAskYes(index),
                     onNo: { onAsk?(ask, .no) }, onYes: { onAsk?(ask, .yes) })
    }

    // MARK: Accessibility

    /// One element for the whole card, laid over the title line: the summary, the status as its value, open on
    /// activate, and the row menu's actions. Wrapped in `home.row.<i>.unseen` while new, as the old card's (a shared
    /// copy's too, whose dot is on its sender line).
    @ViewBuilder private func summaryElement(_ status: LibraryRowStatus?) -> some View {
        let element = Color.clear
            .accessibilityElement()
            .accessibilityLabel(summaryText(status))
            .accessibilityValue(status?.accessibilityValue ?? row.kind)
            .accessibilityHint(onOpen == nil ? "" : "Opens the transcript")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { onOpen?() }
            .accessibilityActions {
                ForEach(accessibilityActions) { action in
                    Button(action.title, action: action.perform)
                }
            }
            .accessibilityIdentifier(AX.Home.rowStatus(index))
            .accessibilitySortPriority(1)
        if isUnseen(status) {
            element
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AX.Home.rowUnseen(index))
                .accessibilitySortPriority(1)
        } else {
            element
        }
    }

    private func summaryText(_ status: LibraryRowStatus?) -> String {
        guard let text = status?.text else { return summary }
        return summary + " " + text + "."
    }

    // MARK: Status

    /// The own recording's status, read live (its stage and the processing monitor); nil for a shared copy or a row
    /// with no recording.
    private var liveStatus: LibraryRowStatus? {
        guard let recording, !GoneModels.isGone(recording) else { return nil }
        return LibraryRowStatus.make(stage: recording.stage, queueReason: recording.queueReason,
                                     hasUnseenResult: recording.hasUnseenResult,
                                     snapshot: env.monitor.snapshot(for: recording.id),
                                     setupFailed: env.models.hasFailed)
    }

    private func isUnseen(_ status: LibraryRowStatus?) -> Bool {
        guard let status else { return row.isUnseen }
        return status == .ready(isNew: true)
    }

    private static func isReady(_ status: LibraryRowStatus) -> Bool {
        if case .ready = status { return true }
        return false
    }

    private static let recordText = Color.adaptive(light: DS.Colour.recordStrong, dark: DS.Colour.record)
}

/// A row action as a VoiceOver custom action (the context menu's, so both do the same). Text only: an accessibility
/// client (VoiceOver, Voice Control, XCUITest, `axe`) reading a custom action's image makes UIKit draw and PNG-encode
/// it on every query (`redesign-gate-f1.md` "Where the time goes").
struct RowAccessibilityAction: Identifiable {
    let title: String
    let perform: () -> Void
    var id: String { title }
}

/// The processing ring of line 3 (as the old `RecordingRow`'s was).
private struct HomeProgressRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(DS.Colour.accent.opacity(0.16), lineWidth: 2)
            Circle()
                .trim(from: 0, to: Swift.max(0.04, Swift.min(1, fraction)))
                .stroke(DS.Colour.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.snappy, value: fraction)
        }
        .padding(1)
        .accessibilityHidden(true)
    }
}
