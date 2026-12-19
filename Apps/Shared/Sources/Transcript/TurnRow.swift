import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// One speaker turn of the ready transcript (redesign §2.3.3, §4.9; round 3): a 3 pt bar in the speaker's colour down
/// the whole turn's leading edge (every turn, also where the name is not repeated), a header line (the speaker's name
/// in their colour when the speaker changes, the Mac audio and bookmark glyphs, the time at the trailing edge), then
/// the text in ink. Tapping anywhere on the turn plays from its start (and pauses when it is already playing); the
/// name and the time are their own buttons and win over that tap. The playing turn sits on a soft accent wash.
///
/// Equatable on its values only (`TurnRowContent`, in the kit, where `TurnRowEqualityTests` pins every value into
/// `==`): the list applies `.equatable()`, so a playback tick that moves the highlight re-renders just the rows whose
/// highlight changed. Taps go through the shared `actions` box, which always holds the latest callbacks.
///
/// On a shared transcript (`speakerActions` false; `sharing-ui.md` "Read-only turns") the speaker's name is plain text
/// and Change speaker is never offered.
struct TurnRow: View, Equatable {
    /// Every value the row draws (the kit's `TurnRowContent`): the row is built from it and compared by it, so no
    /// value can be drawn without being part of `==`.
    let content: TurnRowContent
    let actions: TurnActionsBox

    private var index: Int { content.index }
    private var speaker: TranscriptSpeaker? { content.speaker }
    private var timestamp: String { content.timestamp }
    private var spokenTime: String { content.spokenTime }
    private var text: String { content.text }
    private var hasMark: Bool { content.hasMark }
    private var highlights: TurnHighlights { content.highlights }
    private var showsSpeaker: Bool { content.showsSpeaker }
    private var isPlayingTurn: Bool { content.isPlayingTurn }
    private var flash: Bool { content.flash }
    private var canPlay: Bool { content.canPlay }
    private var speakerActions: Bool { content.speakerActions }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isHovered = false

    static func == (a: TurnRow, b: TurnRow) -> Bool {
        a.content == b.content && a.actions === b.actions
    }

    /// Change speaker is offered: the kit's rule (the user's own transcript, a turn with a speaker) and an action to run.
    private var offersChangeSpeaker: Bool { content.offersChangeSpeaker && actions.current?.changeSpeaker != nil }

    private func onChip() { actions.current?.chip?(index) }
    private func onPlay() { actions.current?.play(index) }
    private func onChangeSpeaker() { actions.current?.changeSpeaker?(index) }
    private func onCopyTurn() { actions.current?.copyTurn(index) }
    private func onCopyText() { actions.current?.copyText(index) }
    private func onStartSection() { actions.current?.startSection?(index) }

    var body: some View {
        rowBody
        .background {
            // The playing turn's wash (accent 8 %, radius 12; the now-playing phrase's own mark still reads on it), the
            // pressed flash after a tap, and the Mac's hover: one rounded fill over the time column, the bar and the
            // text, reaching 8 pt past the text.
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(flash || (isHovered && canPlay && !isPlayingTurn) ? DS.Colour.neutralFill : Self.playingWash)
                .padding(.leading, -washLeading)
                .padding(.trailing, -8)
                .padding(.vertical, -6)
                .opacity(flash || isPlayingTurn || (isHovered && canPlay) ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: isPlayingTurn)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        #if os(iOS)
        // Always reported: without the audio here the screen pulses the bottom slot; while recording it does nothing.
        // iPhone only. On the Mac (glass build of 2026-12-19, decision 3) the text is selectable instead: the time and
        // the speaker's name are the buttons that play, a double-click on the text plays, and a drag selects.
        .onTapGesture { onPlay() }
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
            if offersChangeSpeaker {
                Divider()
                Button(CopyControl.title("Change speaker…", mac: "Change Speaker…"), systemImage: "arrow.left.arrow.right") {
                    onChangeSpeaker()
                }
                .accessibilityIdentifier(AX.Transcript.TurnMenu.changeSpeaker(index))
            }
            // V13 (`tag-sections.md`): sections by hand, never on a shared transcript.
            if actions.current?.startSection != nil {
                Divider()
                Button(CopyControl.title(SectionCopy.startHere, mac: SectionCopy.startHereMac),
                       systemImage: "text.line.first.and.arrowtriangle.forward") { onStartSection() }
                    .accessibilityIdentifier(AX.Transcript.TurnMenu.startSection(index))
            }
        }
        .tint(DS.Colour.ink)   // menu glyphs in ink: accent means only "playing now"
        .accessibilityElement(children: .contain)
        .accessibilityValue(isPlayingTurn ? "playing" : "")
        .accessibilityIdentifier(AX.Transcript.turn(index))
    }

    /// The redesign of 2026-12-16 (`transcript-redesign.md` "Turns", both roots): a time column (42 pt on the iPhone,
    /// 36 on the Mac, right-aligned), then the speaker's 3 pt bar and, 10 pt in, the name (when the speaker changes)
    /// over the text. At accessibility sizes the time goes back under the name, as before, so the text keeps its width.
    @ViewBuilder private var rowBody: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                header
                textView
            }
            .overlay(alignment: .leading) { speakerBar.offset(x: -Self.barInset) }
        } else {
            HStack(alignment: .top, spacing: Self.timeGap) {
                timestampView
                    .frame(width: Self.timeColumn, alignment: .trailing)
                VStack(alignment: .leading, spacing: 4) {
                    if showsSpeaker || hasMark {
                        leading.frame(minHeight: 18)
                    }
                    textView
                }
                .padding(.leading, Self.textInset)
                .overlay(alignment: .leading) { speakerBar }
            }
        }
    }

    private var washLeading: CGFloat { dynamicTypeSize.isAccessibilitySize ? Self.washLeading : 6 }

    private var textView: some View {
            HighlightedText(text: text, highlights: highlights)
                .font(Self.textFont)
                .lineSpacing(Self.textLineSpacing)   // iPhone 16 pt on a 23 pt line; Mac 15 on 22
                .foregroundStyle(DS.Colour.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                // Selectable (a drag selects, ⌘C copies the selection); a double-click plays from this turn. If the
                // two ever fight, selection is the one to keep (decision 3): drop the gesture.
                .textSelection(.enabled)
                .simultaneousGesture(TapGesture(count: 2).onEnded { onPlay() })
                #endif
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenLabel)
                .accessibilityValue(highlights.nowPlaying == nil ? "" : "Now playing")
                .accessibilityHint(canPlay ? "Plays from here" : "")
                .accessibilityAddTraits(canPlay ? .isButton : [])
                .accessibilityAction { onPlay() }
                .accessibilityAction(named: CopyControl.title("Copy turn", mac: "Copy Turn")) { onCopyTurn() }
                .modifier(ChangeSpeakerAction(enabled: offersChangeSpeaker, perform: onChangeSpeaker))
                .accessibilityIdentifier(AX.Transcript.turnText(index))
                .accessibilitySortPriority(2)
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
            if showsSpeaker, let speaker, !speakerActions {
                // A shared transcript: the name as plain text, in the speaker's colour (nothing to open or change).
                Text(speaker.chipName)
                    .font(DS.Typo.meta.weight(Self.nameWeight(speaker)))
                    .foregroundStyle(Self.nameColour(speaker))
                    .lineLimit(1)
                    .accessibilityLabel(TranscriptSpeakersLine.chipLabel(speaker))
                    .accessibilityIdentifier(AX.Transcript.turnChip(index))
                    .accessibilitySortPriority(3)
                    .staticTextOnMac()
            } else if showsSpeaker, let speaker {
                Button { onName(speaker) } label: {
                    Text(speaker.chipStyle == .suggested ? "\(speaker.chipName)?" : speaker.chipName)
                        .font(DS.Typo.meta.weight(Self.nameWeight(speaker)))
                        .foregroundStyle(Self.nameColour(speaker))
                        .lineLimit(1)
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, hitBleed)   // a 44 pt hit area on a 20 pt line
                .accessibilityLabel(TranscriptSpeakersLine.chipLabel(speaker))
                .accessibilityHint(nameHint(speaker))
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
        // 12 pt tabular; the playing turn's time in accent, semibold (accent means "playing now").
        let label = Text(timestamp)
            .font(.system(size: 12, weight: isPlayingTurn ? .semibold : .regular).monospacedDigit())
            .foregroundStyle(isPlayingTurn ? DS.Colour.accentText : DS.Colour.tertiary)
            .lineLimit(1)
            .fixedSize()
        if canPlay || Self.timeAlwaysPlays {
            Button { onPlay() } label: {
                label
                    .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? DS.Space.hit : Self.timeColumn,
                           minHeight: DS.Space.hit, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, hitBleed)
            .accessibilityLabel(spokenTime)
            .accessibilityHint(canPlay ? "Plays from here" : "")
            .accessibilityIdentifier(AX.Transcript.turnTimestamp(index))
            .accessibilitySortPriority(1)
        } else {
            label
                .accessibilityLabel(spokenTime)
                .accessibilityIdentifier(AX.Transcript.turnTimestamp(index))
                .accessibilitySortPriority(1)
        }
    }

    // MARK: Speaker colour

    /// The speaker's bar down the turn's leading edge (round 3): 3 pt, in the speaker's dot colour, on every turn
    /// that has a speaker (also where the name is not repeated), hanging in the reading column's margin so the text
    /// keeps its measure. A suggested speaker ("Karan?") draws in its own slot, like its dashed chip, never in the
    /// suggested person's colour. While VoiceOver or Switch Control runs it is hidden; otherwise it is an element
    /// (`transcript.turn.<i>.bar`, value the colour's name) so UI tests can check it.
    @ViewBuilder private var speakerBar: some View {
        if let speaker {
            Capsule(style: .continuous)
                .fill(SpeakerPalette.colour(slot: speaker.slot).dot)
                .frame(width: Self.barWidth)
                .padding(.vertical, 1)
                .modifier(BarAccessibility(index: index, colourName: SpeakerPalette.name(slot: speaker.slot)))
        }
    }

    static let barWidth: CGFloat = 3
    /// From the text's leading edge to the bar's leading edge (the bar sits in the 20 pt margin).
    static let barInset: CGFloat = 12
    /// The playing wash and the flash reach this far left of the text: 4 pt past the bar.
    static let washLeading: CGFloat = 16

    /// The playing turn's wash: accent at 8 % (light) / 13 % (dark) (`transcript-redesign.md` "Turns").
    static let playingWash = Color.adaptive(light: Color(hex: 0x2457F5, opacity: 0.08),
                                            dark: Color(hex: 0x5B82FF, opacity: 0.13))

    /// The time column (right-aligned), the gap after it, and the text's inset past the bar's leading edge.
    #if os(macOS)
    static let timeColumn: CGFloat = 36
    static let textFont = DS.Typo.transcript
    static let textLineSpacing: CGFloat = 4
    #else
    static let timeColumn: CGFloat = 42
    static let textFont = DS.Typo.cardBody
    static let textLineSpacing: CGFloat = 3.3
    #endif
    static let timeGap: CGFloat = 8
    static let textInset: CGFloat = 13

    /// Every speaker's name is drawn in its colour's text shade; a suggestion ("Karan?") stays secondary, as before.
    static func nameColour(_ s: TranscriptSpeaker) -> Color {
        s.chipStyle == .suggested ? DS.Colour.secondary : SpeakerPalette.colour(slot: s.slot).text
    }

    /// A person (named or recognised) is semibold; an unnamed voice ("Speaker 2") regular, lighter.
    static func nameWeight(_ s: TranscriptSpeaker) -> Font.Weight {
        s.chipStyle == .unnamed ? .regular : .semibold
    }

    /// The name's button. iPhone: the speaker (profile or naming), as before. Mac: a voice that still needs a name
    /// opens naming; a named or recognised person's name plays from this turn, as the time does (their page is in
    /// the chip's menu, Open Karan).
    private func onName(_ speaker: TranscriptSpeaker) {
        #if os(macOS)
        switch speaker.chipStyle {
        case .unnamed, .suggested: onChip()
        case .filled: onPlay()
        }
        #else
        onChip()
        #endif
    }

    private func nameHint(_ s: TranscriptSpeaker) -> String {
        #if os(macOS)
        if case .filled = s.chipStyle { return "Plays from here" }
        #endif
        return chipHint(s)
    }

    /// Mac: the time is always a button (without the audio here it pulses the audio line, as a click on the turn
    /// did). iPhone: a button only while the turn can play; the whole turn takes the tap otherwise.
    #if os(macOS)
    static let timeAlwaysPlays = true
    #else
    static let timeAlwaysPlays = false
    #endif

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

/// The speaker bar is decoration for VoiceOver and Switch Control (the turn already names its speaker); without them
/// it is an element with an identifier and the colour's name, which UI tests read.
private struct BarAccessibility: ViewModifier {
    let index: Int
    let colourName: String
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl

    func body(content: Content) -> some View {
        if voiceOver || switchControl {
            content.accessibilityHidden(true)
        } else {
            content
                .accessibilityElement()
                // A role, so macOS publishes the value (a role-less element's value is dropped; G3b).
                .accessibilityAddTraits(.isStaticText)
                .accessibilityLabel("Speaker colour")
                .accessibilityValue(colourName)
                .accessibilityIdentifier(AX.Transcript.turnBar(index))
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
