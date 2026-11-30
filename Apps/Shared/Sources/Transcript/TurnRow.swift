import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Highlights inside one turn's text (Character offsets into the displayed text).
struct TurnHighlights: Equatable {
    var nowPlaying: Range<Int>?
    var searchHits: [Range<Int>] = []
    var currentHit: Range<Int>?
    static let none = TurnHighlights()
}

/// One speaker turn of the ready transcript (redesign §2.3.3, §4.9): a header line (the speaker's dot and name when
/// the speaker changes, the Mac audio and bookmark glyphs, the time at the trailing edge), then the text. Tapping
/// anywhere on the turn plays from its start (and pauses when it is already playing); the name and the time are
/// their own buttons and win over that tap. The playing turn has a 3 pt accent bar in the margin.
///
/// Equatable on its values only: the list applies `.equatable()`, so a playback tick that moves the highlight
/// re-renders just the rows whose highlight changed. Taps go through the shared `actions` box, which always holds
/// the latest callbacks.
struct TurnRow: View, Equatable {
    let index: Int
    let speaker: TranscriptSpeaker?
    let timestamp: String
    /// The turn's start for VoiceOver ("7 seconds").
    let spokenTime: String
    let text: String
    let hasMark: Bool
    let highlights: TurnHighlights
    /// Whether the header names the speaker: only when the speaker differs from the previous turn's.
    let showsSpeaker: Bool
    /// The turn that holds the playback position: the accent bar in the margin.
    let isPlayingTurn: Bool
    /// The 0.25 s pressed flash after a tap.
    let flash: Bool
    /// False when the audio is not on this device (not in iCloud, not downloaded yet, or not syncing here) or a
    /// recording is running: the time is plain text, and a tap does not play.
    var canPlay: Bool = true
    let actions: TurnActionsBox

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isHovered = false

    static func == (a: TurnRow, b: TurnRow) -> Bool {
        a.index == b.index && a.speaker == b.speaker && a.timestamp == b.timestamp && a.spokenTime == b.spokenTime
            && a.text == b.text && a.hasMark == b.hasMark && a.highlights == b.highlights
            && a.showsSpeaker == b.showsSpeaker && a.isPlayingTurn == b.isPlayingTurn && a.flash == b.flash
            && a.canPlay == b.canPlay && a.actions === b.actions
    }

    private func onChip() { actions.current?.chip(index) }
    private func onPlay() { actions.current?.play(index) }
    private func onChangeSpeaker() { actions.current?.changeSpeaker(index) }
    private func onCopyTurn() { actions.current?.copyTurn(index) }
    private func onCopyText() { actions.current?.copyText(index) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            HighlightedText(text: text, highlights: highlights)
                .font(DS.Typo.transcript)
                .lineSpacing(DS.Typo.transcriptLineSpacing)   // iPhone 17 pt on a 26 pt line; Mac 15 on 24
                .foregroundStyle(DS.Colour.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenLabel)
                .accessibilityValue(highlights.nowPlaying == nil ? "" : "Now playing")
                .accessibilityHint(canPlay ? "Plays from here" : "")
                .accessibilityAddTraits(canPlay ? .isButton : [])
                .accessibilityAction { onPlay() }
                .accessibilityAction(named: CopyControl.title("Copy turn", mac: "Copy Turn")) { onCopyTurn() }
                .modifier(ChangeSpeakerAction(enabled: speaker != nil, perform: onChangeSpeaker))
                .accessibilityIdentifier(AX.Transcript.turnText(index))
                .accessibilitySortPriority(2)
        }
        .background {
            // The pressed flash after a tap, and the Mac's hover: a quiet fill bleeding 8 pt past the text.
            RoundedRectangle(cornerRadius: flash ? 12 : 8, style: .continuous)
                .fill(DS.Colour.neutralFill)
                .padding(.horizontal, -8)
                .padding(.vertical, -6)
                .opacity(flash || (isHovered && canPlay) ? 1 : 0)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .leading) {
            if isPlayingTurn {
                Capsule(style: .continuous)
                    .fill(DS.Colour.accent)
                    .frame(width: 3)
                    .offset(x: -10)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        // Always reported: without the audio here the screen pulses the bottom slot; while recording it does nothing.
        .onTapGesture { onPlay() }
        #if os(macOS)
        .onHover { isHovered = $0 }
        .pointerStyle(canPlay ? .link : nil)
        #endif
        .contextMenu {
            if canPlay {
                Button(CopyControl.title("Play from here", mac: "Play from Here"), systemImage: "play.fill") { onPlay() }
                    .accessibilityIdentifier(AX.Transcript.TurnMenu.play(index))
            }
            Button(CopyControl.title("Copy turn", mac: "Copy Turn"), systemImage: "doc.on.doc") { onCopyTurn() }
                .accessibilityIdentifier(AX.Transcript.TurnMenu.copy(index))
            Button(CopyControl.title("Copy text", mac: "Copy Text"), systemImage: "text.alignleft") { onCopyText() }
                .accessibilityIdentifier(AX.Transcript.TurnMenu.copyText(index))
            if speaker != nil {
                Divider()
                Button(CopyControl.title("Change speaker…", mac: "Change Speaker…"), systemImage: "arrow.left.arrow.right") {
                    onChangeSpeaker()
                }
                .accessibilityIdentifier(AX.Transcript.TurnMenu.changeSpeaker(index))
            }
        }
        .tint(DS.Colour.ink)   // menu glyphs in ink: accent means only "playing now"
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Transcript.turn(index))
    }

    /// "Karan, 7 seconds. Uh yes, testing…": always names the speaker, even when the header does not.
    private var spokenLabel: String {
        guard let speaker else { return "\(spokenTime). \(text)" }
        return "\(speaker.name), \(spokenTime). \(text)"
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                leading
                timestampView
            }
        } else {
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 8)
                timestampView
            }
            .frame(minHeight: 20)
        }
    }

    @ViewBuilder private var leading: some View {
        HStack(spacing: 8) {
            if showsSpeaker, let speaker {
                Button { onChip() } label: {
                    HStack(spacing: 6) {
                        SpeakerDot(slot: speaker.slot)
                        Text(speaker.chipStyle == .suggested ? "\(speaker.chipName)?" : speaker.chipName)
                            .font(DS.Typo.subheadline.weight(.semibold))
                            .foregroundStyle(speaker.isLabelled ? SpeakerPalette.colour(slot: speaker.slot).text
                                             : DS.Colour.secondary)
                            .lineLimit(1)
                    }
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, hitBleed)   // a 44 pt hit area on a 20 pt line
                .accessibilityLabel(TranscriptSpeakersLine.chipLabel(speaker))
                .accessibilityHint(chipHint(speaker))
                .accessibilityIdentifier(AX.Transcript.turnChip(index))
                .accessibilitySortPriority(3)
            }
            if let speaker, speaker.heardThroughMacAudio, showsSpeaker {
                // Heard through Mac audio (the far side of a call): a quiet glyph beside the name.
                Image(systemName: RecordingSourceCopy.heardThroughMacAudioSymbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .help(RecordingSourceCopy.heardThroughMacAudio)
                    .accessibilityLabel(RecordingSourceCopy.heardThroughMacAudio)
                    .accessibilityIdentifier(AX.Transcript.turnSource(index))
                    .accessibilitySortPriority(3)
            }
            if hasMark {
                Image(systemName: "bookmark.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(DS.Colour.accent)
                    .accessibilityLabel("Marked moment")
                    .accessibilityIdentifier(AX.Transcript.turnMark(index))
                    .accessibilitySortPriority(3)
            }
        }
    }

    /// The name and time buttons keep a 44 pt hit area that bleeds over the 20 pt header line; at accessibility sizes
    /// the header stacks and the text is taller than 44 pt anyway, so nothing bleeds.
    private var hitBleed: CGFloat { dynamicTypeSize.isAccessibilitySize ? 0 : -12 }

    /// Read last (spec 4.9: name, text, timestamp), and spoken as "7 seconds", not "0:07".
    @ViewBuilder private var timestampView: some View {
        let label = Text(timestamp)
            .font(DS.Typo.monoSmall)
            .foregroundStyle(DS.Colour.tertiary)
            .lineLimit(1)
            .fixedSize()
        if canPlay {
            Button { onPlay() } label: {
                label
                    .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, hitBleed)
            .accessibilityLabel(spokenTime)
            .accessibilityHint("Plays from here")
            .accessibilityIdentifier(AX.Transcript.turnTimestamp(index))
            .accessibilitySortPriority(1)
        } else {
            label
                .accessibilityLabel(spokenTime)
                .accessibilityIdentifier(AX.Transcript.turnTimestamp(index))
                .accessibilitySortPriority(1)
        }
    }

    private func chipHint(_ s: TranscriptSpeaker) -> String {
        switch s.chipStyle {
        case .unnamed: "Name this speaker"
        case .suggested: "Confirm or change who this is"
        case .filled(let recognised):
            s.profileID == nil ? "Change who this is"
                : (recognised ? "Recognised automatically. Opens voice profile" : "Opens voice profile")
        }
    }
}

/// VoiceOver's "Change speaker…" action, only on a turn that has a speaker.
private struct ChangeSpeakerAction: ViewModifier {
    let enabled: Bool
    let perform: () -> Void
    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: CopyControl.title("Change speaker…", mac: "Change Speaker…"), perform)
        } else {
            content
        }
    }
}

/// A speaker-less paragraph while speakers are pending (redesign §2.3.4): the time, then the text, on the ground like
/// a ready turn. It plays from its start when tapped, while the audio is here and nothing is recording.
struct PendingParagraph: View {
    let timestamp: String
    let text: String
    var canPlay: Bool = false
    var onPlay: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(timestamp)
                .font(DS.Typo.monoSmall)
                .foregroundStyle(DS.Colour.tertiary)
            Text(text)
                .font(DS.Typo.transcript)
                .lineSpacing(DS.Typo.transcriptLineSpacing)
                .foregroundStyle(DS.Colour.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
        .onTapGesture { if canPlay { onPlay() } }
        .accessibilityElement(children: .combine)
        .accessibilityHint(canPlay ? "Plays from here" : "")
        .accessibilityAddTraits(canPlay ? .isButton : [])
        .accessibilityAction { if canPlay { onPlay() } }
    }
}

// MARK: - Highlighted text

/// Draws a rounded accent fill behind marked runs (the `mark` style: accent 10%, radius 6).
private struct MarkAttribute: TextAttribute {
    var opacity: Double
}

private struct MarkRenderer: TextRenderer {
    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let mark = run[MarkAttribute.self] else { continue }
                let bounds = run.typographicBounds.rect.insetBy(dx: -3, dy: -1)
                ctx.fill(Path(roundedRect: bounds, cornerRadius: 6), with: .color(DS.Colour.accent.opacity(mark.opacity)))
            }
        }
        for line in layout { ctx.draw(line) }
    }
}

/// Turn text with the now-playing phrase and search matches marked.
struct HighlightedText: View {
    let text: String
    let highlights: TurnHighlights

    var body: some View {
        if highlights == .none {
            Text(text)
        } else {
            segmented.textRenderer(MarkRenderer())
        }
    }

    private struct Segment { var range: Range<Int>; var marked: Bool; var current: Bool }

    private var segmented: Text {
        let chars = Array(text)
        let n = chars.count
        var bounds: Set<Int> = [0, n]
        let marked = ([highlights.nowPlaying].compactMap { $0 } + highlights.searchHits).map { clamp($0, n) }
        let current = highlights.currentHit.map { clamp($0, n) }
        for r in marked + [current].compactMap({ $0 }) { bounds.insert(r.lowerBound); bounds.insert(r.upperBound) }
        let points = bounds.sorted()
        var result = Text("")
        for (a, b) in zip(points, points.dropFirst()) where a < b {
            let piece = String(chars[a..<b])
            let isCurrent = current.map { $0.lowerBound <= a && b <= $0.upperBound } ?? false
            let isMarked = isCurrent || marked.contains { $0.lowerBound <= a && b <= $0.upperBound }
            if isMarked {
                let segment = Text(piece)
                    .foregroundStyle(DS.Colour.accentText)
                    .customAttribute(MarkAttribute(opacity: isCurrent ? 0.24 : 0.10))
                result = Text("\(result)\(segment)")
            } else {
                result = Text("\(result)\(Text(piece))")
            }
        }
        return result
    }

    private func clamp(_ r: Range<Int>, _ n: Int) -> Range<Int> {
        Swift.max(0, Swift.min(n, r.lowerBound))..<Swift.max(0, Swift.min(n, r.upperBound))
    }
}
