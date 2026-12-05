import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// One recording in the iPhone Library and the Mac list (redesign §2.1.1, §3.4, §4.6): a plain row on the ground
/// colour, no card.
///
/// ```
/// ●  Weekly sync                                    12:48
///    Morning. Before we start, can we go through what's
///    left on the list from last week? Sure. The supplier…
///    Liam and 1 other                  [💼 Work] [💡 Ideas] +1
/// ```
///
/// Line 1: the unseen dot (hanging in the leading inset, so titles stay aligned), the title and the duration. Line 2: the two-line preview (the summary's overview when a ready summary exists, O1; else the transcript's start). Line 3: the speaker text, or the status while the recording is not
/// ready (one indicator, never two), and up to two tag chips that filter by their tag. At accessibility text sizes
/// the title takes 2 lines, the preview 3, and the chips move to a line of their own.
///
/// VoiceOver reads the row as one element (`LibraryRowText.accessibilitySummary`, the status as its value) followed by
/// the tag chips as buttons ("Filter by tag Work"). Its custom actions come from `recordingRowActions(...)`, which
/// the caller applies to the row. Accessibility ids: the row `library.card.<i>`; the overview `library.card.<i>.overview`
/// (label "Summary: …"; only when line 2 is the overview); the summary element
/// `library.card.<i>.status` (value `recording`, `processing`, `waiting`, `failed`, `new` or `ready`), wrapped while
/// the result is unseen in a container `library.card.<i>.unseen`; the chips `library.card.<i>.tag.<j>`.
struct RecordingRow: View {
    enum Metrics { case phone, mac }

    let recording: Recording
    let index: Int
    let tags: [Tag]
    let status: LibraryRowStatus
    let metrics: Metrics
    let isSelected: Bool
    let onTagTap: (UUID) -> Void
    let onOpen: (() -> Void)?
    /// The search's keyword (round 3): marked in the title, and the transcript's matching excerpt in place of the
    /// preview. Empty when not searching.
    let keyword: String
    /// The people the recording is shared with, by label (`SharingIndex.sharedNames`): an 11 pt `person.2.fill` after
    /// the title, and ", shared with Sam" in the row's VoiceOver summary. Empty when it is shared with nobody.
    let sharedWith: [String]

    @Environment(AppEnvironment.self) private var env
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.recordingRowAccessibilityActions) private var actions
    /// The height of the title's first line (17 pt headline on a 22 pt line), so the unseen dot centres on it at any
    /// text size, also when the title wraps to two lines.
    @ScaledMetric(relativeTo: .headline) private var phoneTitleLine: CGFloat = 22

    /// - Parameters:
    ///   - index: the row's place in display order (`library.card.<index>`), counting duplicate rows in grouped view.
    ///   - tags: the recording's tags in display order (`recording.tags(resolvingIn:)`).
    ///   - status: `LibraryRowStatus.make(...)` with the processing monitor's snapshot for this recording.
    ///   - isSelected: the Mac list's selection (an `accentFill` rounded rectangle behind the row).
    ///   - onTagTap: a tag chip was tapped: filter by that tag.
    ///   - onOpen: the row's tap and VoiceOver's default action (open the transcript; the Mac selects). nil when the
    ///     caller handles taps itself.
    ///   - keyword: the search's keyword, trimmed; empty when not searching.
    ///   - sharedWith: the people it is shared with (the shared marker); empty for none.
    init(recording: Recording, index: Int, tags: [Tag], status: LibraryRowStatus, metrics: Metrics,
         isSelected: Bool = false, keyword: String = "", sharedWith: [String] = [], onTagTap: @escaping (UUID) -> Void,
         onOpen: (() -> Void)? = nil) {
        self.recording = recording; self.index = index; self.tags = tags; self.status = status
        self.metrics = metrics; self.isSelected = isSelected; self.keyword = keyword; self.sharedWith = sharedWith
        self.onTagTap = onTagTap; self.onOpen = onOpen
    }

    /// The most tag chips a row shows; the rest are "+N".
    static let maxTagChips = 2

    var body: some View {
        // Deleted (by sync from another device) while the row is still on screen, e.g. during its removal: it would
        // only show stale values, so it shows nothing (`GoneModels`).
        if !GoneModels.isGone(recording) { row }
    }

    private var isLarge: Bool { metrics == .phone && dynamicTypeSize.isAccessibilitySize }
    private var m: RowMetrics { RowMetrics(metrics) }
    private var shownTags: ArraySlice<Tag> { tags.prefix(Self.maxTagChips) }
    private var moreTags: Int { Swift.max(0, tags.count - Self.maxTagChips) }

    @ViewBuilder private var row: some View {
        let content = VStack(alignment: .leading, spacing: 0) {
            titleLine
            preview.padding(.top, m.titleToPreview)
            metaLine.padding(.top, m.previewToMeta)
            if isLarge, !tags.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) { tagChips }
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, m.inset)
        .padding(.vertical, m.verticalInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { selection }
        .background { summaryElement }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Library.card(index))
        if let onOpen {
            content.onTapGesture(perform: onOpen)
        } else {
            content
        }
    }

    // MARK: Line 1

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            let title = recording.displayTitle
            MarkedText(text: title, range: keyword.isEmpty ? nil : SearchFold.firstRange(of: keyword, in: title),
                       onSelectedRow: isSelected)
                .font(DS.Typo.listTitle)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(isLarge ? 2 : 1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .overlay(alignment: .topLeading) { if isUnseen { unseenDot } }
            // Shared with someone (`sharing-ui.md` "Markers"): the summary element says so to VoiceOver.
            if !sharedWith.isEmpty {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colour.secondary)
            }
            Spacer(minLength: 0)
            if recording.stage != .capturing {
                Text(DisplayFormat.duration(recording.duration))
                    .font(DS.Typo.mono)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize()
            }
        }
        .frame(minHeight: m.titleLine)
        .accessibilityHidden(true)
    }

    private var isUnseen: Bool { status == .ready(isNew: true) }

    /// The accent dot (8 pt; 6 pt in the Mac's narrower 12 pt inset) centred in the leading inset and on the title's
    /// first line.
    private var unseenDot: some View {
        let size: CGFloat = metrics == .phone ? 8 : 6
        return Circle()
            .fill(DS.Colour.accent)
            .frame(width: size, height: size)
            .frame(height: metrics == .phone ? phoneTitleLine : m.titleLine)
            .offset(x: -(m.inset + size) / 2)
    }

    // MARK: Line 2

    /// The keyword's excerpt from the transcript (two lines, the match marked), or the usual preview when the match is
    /// only in the title, a name or a tag, or nothing is searched. Cut from what Find in transcript reaches (fillers
    /// left out when the transcript hides them), so an excerpt always means the transcript opens on a match.
    @ViewBuilder private var preview: some View {
        if !keyword.isEmpty, recording.stage == .ready,
           let excerpt = KeywordExcerptCache.shared.excerpt(for: recording, keyword: keyword,
                                                            hideFillers: env.settings.removeFillers) {
            MarkedText(text: excerpt.text, range: excerpt.matchRange, onSelectedRow: isSelected)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(isLarge ? 3 : 2, reservesSpace: !isLarge)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Match: \(excerpt.text)")
                .accessibilityIdentifier(AX.Library.cardExcerpt(index))
                .accessibilitySortPriority(0.5)
        } else {
            usualPreview
        }
    }

    /// The summary's overview when the recording has a ready summary (O1, 2026-12-03 at Liam's request), else the
    /// transcript's start or a placeholder. The overview is read through `SummaryPreviewCache`, which decodes a stored
    /// summary once (reading `summaryData` here also redraws the row when a summary is made or arrives).
    @ViewBuilder private var usualPreview: some View {
        let overview = recording.stage == .ready ? SummaryPreviewCache.shared.overview(for: recording) : nil
        let preview = LibraryCardPreview.make(previewText: recording.previewText, overview: overview,
                                              stage: recording.stage, noSpeech: recording.noSpeech,
                                              queueReason: ProcessingViewState.queueReason(
                                                  snapshot: env.monitor.snapshot(for: recording.id),
                                                  stored: recording.queueReason))
        // A transcript's preview keeps two lines even when it is short, so rows keep one rhythm. A placeholder
        // ("Tap to go back to the recording.", "Transcribing…", "No speech found") is a one-line status, so its row
        // closes up instead of showing an empty second line; it grows once, when the transcript arrives. At
        // accessibility sizes three lines, never reserved.
        let text = Text(preview.text)
            .font(DS.Typo.listBody)
            .foregroundStyle(DS.Colour.secondary)
            .lineLimit(isLarge ? 3 : 2, reservesSpace: !isLarge && !preview.isPlaceholder)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        if preview.isOverview {
            // VoiceOver reads the overview after the row (as it does a keyword excerpt); the transcript's start and
            // the placeholders stay hidden (the status is the row's value).
            text
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(SummaryCopy.rowOverview(preview.text))
                .accessibilityIdentifier(AX.Library.cardOverview(index))
                .accessibilitySortPriority(0.5)
        } else {
            text.accessibilityHidden(true)
        }
    }

    // MARK: Line 3

    private var metaLine: some View {
        HStack(alignment: .center, spacing: 8) {
            leadingMeta
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            if !isLarge { HStack(spacing: 6) { tagChips } }
        }
        .frame(minHeight: m.metaLine)
    }

    @ViewBuilder private var leadingMeta: some View {
        switch status {
        case .recording:
            HStack(spacing: 4) {
                PulsingRecordDot(isPulsing: true)
                Text(LibraryRowStatus.recordingText)
                    .font(DS.Typo.listMeta.weight(.medium))
                    .foregroundStyle(Self.recordText)
            }
        case .processing(let text, let fraction):
            HStack(spacing: 6) {
                RowProgressRing(fraction: fraction).frame(width: 12, height: 12)
                metaText(text)
            }
        case .waiting(let text):
            metaText(text)
        case .failed:
            Text(LibraryRowStatus.failedText)
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.destructive)
                .lineLimit(1)
        case .ready:
            speakerLine
        }
    }

    /// "Liam and 1 other" with each named person in their colour's text shade (round 3); the joining words and "1 other"
    /// stay secondary. VoiceOver reads the row summary, which is unchanged.
    private var speakerLine: some View {
        let parts = LibraryRowText.speakerParts(of: recording)
        let text = parts.reduce(Text(verbatim: "")) { line, part in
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
        return text
            .font(DS.Typo.listMeta)
            .foregroundStyle(DS.Colour.secondary)
            .lineLimit(isLarge ? 2 : 1)
            .truncationMode(.tail)
    }

    private func metaText(_ text: String) -> some View {
        Text(text)
            .font(DS.Typo.listMeta)
            .foregroundStyle(DS.Colour.secondary)
            .lineLimit(isLarge ? 2 : 1)
            .truncationMode(.tail)
    }

    /// Record red as text: `recordStrong` on the light ground (4.5:1; `record` is 3.4:1), `record` on the dark one.
    private static let recordText = Color.adaptive(light: DS.Colour.recordStrong, dark: DS.Colour.record)

    private var speakerText: String { LibraryRowText.speakers(of: recording) }

    /// Up to two chips, each its own button (borderless, so the row's tap does not fire), then "+N" as plain text that
    /// is part of the row's tap.
    @ViewBuilder private var tagChips: some View {
        ForEach(Array(shownTags.enumerated()), id: \.element.id) { j, tag in
            Button {
                onTagTap(tag.id)
            } label: {
                TagChip(emoji: tag.displayEmoji, title: tag.title, size: .row)
                    // A 44 pt touch target on the iPhone without making line 3 taller.
                    .padding(.vertical, m.chipHitPadding)
                    .contentShape(Rectangle())
                    .padding(.vertical, -m.chipHitPadding)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(LibraryRowText.tagFilterLabel(tag.title.isEmpty ? tag.displayEmoji : tag.title))
            .accessibilityIdentifier(AX.Library.cardTag(index, j))
        }
        if moreTags > 0 {
            Text("+\(moreTags)")
                .font(m.moreFont)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    // MARK: Background

    @ViewBuilder private var selection: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.Colour.accentFill)
        }
    }

    // MARK: Accessibility

    /// The row as VoiceOver reads it: one element covering the whole row, sorted before the tag chips. It carries the
    /// status id and value that UI tests wait on ("processing finished" is `new` or `ready`, redesign §7.5).
    @ViewBuilder private var summaryElement: some View {
        let element = Color.clear
            .accessibilityElement()
            .accessibilityLabel(summary)
            .accessibilityValue(status.accessibilityValue)
            .accessibilityHint(onOpen == nil ? "" : "Opens the transcript")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { onOpen?() }
            .accessibilityActions {
                if let actions {
                    Button(RecordingRowMenuCopy.tagsPicker, action: actions.openTags)
                    if let copy = actions.copyTranscript { Button(RecordingRowMenuCopy.copyTranscript, action: copy) }
                    Button(RecordingRowMenuCopy.delete, action: actions.delete)
                }
            }
            .accessibilityIdentifier(AX.Library.cardStatus(index))
            .accessibilitySortPriority(1)
        if isUnseen {
            element
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AX.Library.cardUnseen(index))
                .accessibilitySortPriority(1)
        } else {
            element
        }
    }

    /// "Weekly sync, 12 minutes 48 seconds, Liam and 1 other, tagged Work, Ideas and 1 more." While the
    /// recording is not ready, the status text takes the speakers' place ("…, Transcribing… 1/3."). "New" is the
    /// element's value, so it is not repeated in the label.
    private var summary: String {
        let middle = status.text ?? speakerText
        let duration = recording.stage == .capturing ? "" : DisplayFormat.spokenDuration(recording.duration)
        return LibraryRowText.accessibilitySummary(title: recording.displayTitle, spokenDuration: duration,
                                                   speakers: middle,
                                                   tags: tags.map { $0.title.isEmpty ? $0.displayEmoji : $0.title },
                                                   isNew: false, sharedWith: sharedWith)
    }
}

/// The row's sizes for each platform (redesign §2.1.1: 118 pt on the iPhone; §3.4: about 92 pt on the Mac).
private struct RowMetrics {
    let inset: CGFloat
    let verticalInset: CGFloat
    let titleLine: CGFloat
    let titleToPreview: CGFloat
    let previewToMeta: CGFloat
    let metaLine: CGFloat
    let chipHitPadding: CGFloat
    let moreFont: Font

    init(_ metrics: RecordingRow.Metrics) {
        switch metrics {
        case .phone:
            inset = 20; verticalInset = 12; titleLine = 22; titleToPreview = 4; previewToMeta = 6; metaLine = 22
            chipHitPadding = 11
        case .mac:
            inset = 12; verticalInset = 10; titleLine = 18; titleToPreview = 3; previewToMeta = 5; metaLine = 18
            chipHitPadding = 0
        }
        #if os(macOS)
        moreFont = DS.Typo.listMeta
        #else
        moreFont = DS.Typo.caption
        #endif
    }
}

/// The 12 pt accent progress ring of a processing row (accent 16% track).
private struct RowProgressRing: View {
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
