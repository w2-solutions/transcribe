import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The recording screen (redesign §2.2, §3.6): a `fullScreenCover` over the Library on iPhone, its own Recording
/// window on the Mac. Minimise (Hide on the Mac) dismisses it while the recording carries on; the record key, now a
/// red glass disc whose bars are the live meter, stops and saves it and shows its transcript. The words fill the screen:
/// no title, no date and no separate meter. ⋯ offers this recording's Language and Tags, and Discard.
struct RecordingView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var isStopping = false
    @State private var stopError: String?
    @State private var dockHeight: CGFloat = 160
    @State private var isConfirmingDiscard = false
    @State private var showsTags = false
    @State private var stopCount = 0
    /// Both mode on the Mac: the Mac's sound plays through its built-in speakers (checked every few seconds).
    @State private var playsThroughSpeakers = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recorder: RecorderController { env.recorder }
    private var isPaused: Bool { if case .paused = recorder.state { true } else { false } }
    /// The recorder stops and saves on its own after a system end; this screen only shows the alert.
    private var systemStop: RecorderController.SystemStop? { recorder.systemStop }

    #if os(macOS)
    private let sideInset: CGFloat = 16
    private let topInset: CGFloat = 12
    #else
    private let sideInset: CGFloat = 20
    private let topInset: CGFloat = 4
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topRow
                .padding(.horizontal, sideInset - 4)
            sourceBlock
                .padding(.horizontal, sideInset)
                .padding(.top, 10)
            // The words take the room that is left above the dock and never more, so the newest are always on screen.
            LiveTextArea(text: recorder.liveText, note: recorder.liveTextNote,
                         steady: reduceMotion || env.config.uiTesting,
                         hint: "Transcribed on this \(env.copy.platform.noun). Speakers are separated when you stop.")
                .padding(.horizontal, sideInset)
                .padding(.top, 20)
                .frame(maxHeight: .infinity, alignment: .top)
                .layoutPriority(1)
        }
        .padding(.top, topInset)
        .padding(.bottom, dockHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            dock
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 + 16 }
                .padding(.bottom, dockBottom)
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .repeatingToast(recorder.lastMarkAt.map { "Moment marked \(DisplayFormat.duration($0))" },
                        systemImage: "bookmark.fill", trigger: recorder.marks.count, id: AX.Recording.markToast,
                        topPadding: 60)   // below the status row, so the capsule stays readable
        .sensoryFeedback(.impact(weight: .light), trigger: recorder.marks.count)
        #if os(iOS)
        .sensoryFeedback(.stop, trigger: stopCount)
        #endif
        .ambientBackground(drift: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Recording.screen)
        .onAppear { env.player.stop() }
        // Both mode: whether the Mac's sound plays through its speakers (the headphones hint). Polled, since the user
        // can plug headphones in mid-recording; nothing to check in the other modes or on the iPhone.
        .task(id: recorder.sources == .both && recorder.isActive) {
            guard recorder.sources == .both, recorder.isActive else { playsThroughSpeakers = false; return }
            while !Task.isCancelled {
                playsThroughSpeakers = Platform.outputIsBuiltInSpeaker()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onChange(of: recorder.isActive) { _, active in
            // A new capture: the Mac's single Recording window keeps this view's state between recordings, so the
            // previous recording's finished stop must not leave Stop disabled.
            if active { isStopping = false; stopError = nil }
            // Ended elsewhere (discarded, or a failed start): nothing left to show. A system end shows its alert.
            if !active, !isStopping, recorder.systemEndReason == nil { dismiss() }
        }
        .alert(systemStop.map { RecordingStatus.systemStopTitle($0.reason) } ?? "Recording stopped",
               isPresented: Binding(get: { systemStop != nil }, set: { if !$0 { recorder.acknowledgeSystemStop() } }),
               presenting: systemStop) { stop in
            Button("OK") {
                recorder.acknowledgeSystemStop()
                finish(with: stop.recordingID)
            }
        } message: { stop in
            Text(RecordingStatus.systemStopMessage(stop.reason))
        }
        .alert("Couldn't stop recording", isPresented: Binding(get: { stopError != nil }, set: { if !$0 { stopError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(stopError ?? "")
        }
        .alert("Discard this recording?", isPresented: $isConfirmingDiscard) {
            Button("Discard", role: .destructive) { discard() }
                .accessibilityIdentifier(AX.Recording.discardConfirm)
            Button(title("Keep recording", mac: "Keep Recording"), role: .cancel) {}
        } message: {
            Text("The audio and text so far are deleted. This can't be undone.")
        }
        .sheet(isPresented: $showsTags) {
            if let id = recorder.recordingID {
                TagPicker(mode: .apply(recordingID: id))
            }
        }
    }

    // MARK: Top row

    private var topRow: some View {
        HStack(spacing: 0) {
            roundButton(systemImage: "chevron.down",
                        label: title("Minimise recording", mac: "Hide recording window")) { dismiss() }
                .help(title("Minimise recording", mac: "Hide"))
                .accessibilityIdentifier(AX.Recording.minimiseButton)
            Spacer(minLength: 8)
            statusCapsule
            Spacer(minLength: 8)
            RecordingMoreMenu(isStopping: isStopping, showsTags: $showsTags, isConfirmingDiscard: $isConfirmingDiscard)
        }
    }

    /// The glass circle of the top row: 44 pt on the iPhone, 32 pt on the Mac.
    @ViewBuilder
    private func roundButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        #if os(macOS)
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
        #else
        GlassCircleButton(systemImage: systemImage, accessibilityLabel: label, action: action)
        #endif
    }

    private var statusCapsule: some View {
        HStack(spacing: 9) {
            PulsingRecordDot(isPulsing: RecordingStatus.isLive(recorder.state))
                .frame(width: 8, height: 8)
            Text(RecordingStatus.title(recorder.state, sources: recorder.sources))
                .scaledFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(DisplayFormat.duration(recorder.elapsed))
                .font(DS.Typo.monoStatus)
                .accessibilityLabel(DisplayFormat.duration(recorder.elapsed))
                .accessibilityIdentifier(AX.Recording.elapsed)
        }
        .foregroundStyle(DS.Colour.ink)
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .frame(minHeight: 36)
        .floatingGlass(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RecordingStatus.accessibilityLabel(recorder.state, elapsed: recorder.elapsed, sources: recorder.sources))
        .accessibilityIdentifier(AX.Recording.statusCapsule)
    }

    // MARK: Source, meters and notes (Mac)

    /// What this recording captures, the Both mode's two captioned meters and its notes. The iPhone records the
    /// microphone only and shows none of it.
    @ViewBuilder private var sourceBlock: some View {
        if showsSource {
            VStack(alignment: .leading, spacing: 8) {
                Text(RecordingSourceCopy.sourceLine(recorder.sources))
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(RecordingSourceCopy.sourceLine(recorder.sources))
                    .accessibilityValue(RecordingSourceCopy.sourceLine(recorder.sources))
                    .accessibilityIdentifier(AX.Recording.source)
                if recorder.sources == .both {
                    VStack(spacing: 4) {
                        SourceMeterRow(caption: RecordingSourceCopy.micMeterCaption, stream: .microphone,
                                       id: AX.Recording.levelMeterMic)
                        SourceMeterRow(caption: RecordingSourceCopy.macAudioMeterCaption, stream: .macAudio,
                                       id: AX.Recording.levelMeterMacAudio)
                    }
                    HeadphonesHint(playsThroughSpeakers: playsThroughSpeakers)
                }
                if let note = RecordingSourceCopy.note(recorder.notice, sources: recorder.sources) {
                    macAudioNote(note, offersSettings: recorder.notice == .systemAudioSilent)
                }
            }
        }
    }

    /// The source line shows on a Mac that can record Mac audio (it says what this recording captures). The iPhone,
    /// which records the microphone only, never shows it.
    private var showsSource: Bool { env.macAudioAvailable || recorder.sources != .microphone }

    /// "No sound from Mac audio…" (warning colour, with Open Privacy Settings), "Your Mac's sound is muted…" or
    /// "Mac audio stopped…" (both secondary).
    private func macAudioNote(_ text: String, offersSettings: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "speaker.slash").font(.system(size: 12, weight: .medium))
            }
            .labelStyle(HintLabelStyle(spacing: 6))
            .font(DS.Typo.meta)
            .foregroundStyle(offersSettings ? DS.Colour.warningText : DS.Colour.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityValue(text)
            .accessibilityIdentifier(AX.Recording.macAudioNote)
            if offersSettings {
                LinkButton(RecordingSourceCopy.openPrivacySettings, font: DS.Typo.meta.weight(.semibold)) {
                    openURL(Platform.macAudioSettingsURL)
                }
                .padding(.leading, 18)
                .accessibilityIdentifier(AX.Recording.macAudioNoteOpenSettings)
            }
        }
    }

    // MARK: Dock

    private var dockBottom: CGFloat {
        #if os(macOS)
        16
        #else
        DS.Space.dockBottom - 4
        #endif
    }

    private var dock: some View {
        ControlDock {
            sideButton(systemImage: isPaused ? "play" : "pause",
                       label: isPaused ? "Resume recording" : "Pause recording") {
                Task { isPaused ? await recorder.resume() : await recorder.pause() }
            }
            .disabled(recorder.state == .starting || isStopping)
            .accessibilityIdentifier(AX.Recording.pauseButton)
            RecordKey(mode: keyMode, size: keySize, levels: recorder, label: keyLabel,
                      levelsAccessibilityID: levelsAccessibilityID) { stop() }
                .disabled(isStopping || recorder.systemEndReason != nil)
                .accessibilityIdentifier(AX.Recording.stopButton)
            sideButton(systemImage: "bookmark", label: "Mark this moment") {
                Task { await recorder.markMoment() }
            }
            .disabled(recorder.state == .starting || isStopping)
            .accessibilityIdentifier(AX.Recording.markButton)
        }
    }

    @ViewBuilder
    private func sideButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        #if os(macOS)
        GlassCircleButton(systemImage: systemImage, accessibilityLabel: label, action: action)
            .help(label)
        #else
        GlassCircleButton(systemImage: systemImage, size: .large, accessibilityLabel: label, action: action)
        #endif
    }

    private var keySize: RecordKey.Size {
        #if os(macOS)
        .window
        #else
        .hero
        #endif
    }

    private var keyMode: RecordKey.Mode {
        if isStopping { return .stopping }
        switch recorder.state {
        case .starting: return .starting
        case .recording: return .recording
        case .paused: return .paused
        case .stopping, .idle: return .stopping
        }
    }

    private var keyLabel: String {
        switch keyMode {
        case .starting: "Starting recording"
        case .paused: "Stop recording, paused"
        case .stopping: "Saving recording"
        default: "Stop recording"
        }
    }

    /// Mac, one source: the key's bars are the window's level meter (`recording.levelMeter`). In Both mode the two
    /// captioned meters are; the iPhone has no meter element.
    private var levelsAccessibilityID: String? {
        #if os(macOS)
        recorder.sources == .both ? nil : AX.Recording.levelMeter
        #else
        nil
        #endif
    }

    // MARK: Actions

    private func stop() {
        guard !isStopping else { return }
        isStopping = true
        Task {
            do {
                let id = try await recorder.stop()
                stopCount += 1
                finish(with: id)
            } catch {
                isStopping = false
                if recorder.isActive {
                    stopError = "The recording is still running. \(error.localizedDescription)"
                } else {
                    dismiss()
                }
            }
        }
    }

    /// Deletes what was recorded so far; the screen closes itself when the recorder goes idle.
    private func discard() {
        Task { await recorder.discard() }
    }

    /// Dismisses the cover and shows the transcript (or just the Library if nothing was saved).
    private func finish(with id: UUID?) {
        dismiss()
        if let id { router.showTranscript(id, replacingPath: true) }
    }

    private func title(_ phone: String, mac: String) -> String { CopyControl.title(phone, mac: mac) }
}

/// One captioned meter of a Both recording: "Microphone" or "Mac audio", 22 pt. Only this view reads its 20 Hz levels.
private struct SourceMeterRow: View {
    enum Stream { case microphone, macAudio }
    let caption: String
    let stream: Stream
    let id: String
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let levels = stream == .microphone ? env.recorder.levels : env.recorder.systemLevels
        HStack(spacing: 10) {
            Text(caption)
                .font(DS.Typo.caption)
                .foregroundStyle(DS.Colour.secondary)
                .frame(width: 72, alignment: .leading)
            LiveLevelMeter(levels: Array(levels.suffix(40)), recentCount: 6, maxHeight: 18, height: 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
        .accessibilityValue(caption)
        .accessibilityIdentifier(id)
    }
}

/// "Use headphones so the other side isn't recorded twice." (`HeadphonesHintPolicy`): only while Mac audio carried
/// sound in the last 5 s and plays through the Mac's own speakers. Only this view reads the Mac audio levels.
private struct HeadphonesHint: View {
    let playsThroughSpeakers: Bool
    @Environment(AppEnvironment.self) private var env
    @State private var lastSound: Date?

    var body: some View {
        let recorder = env.recorder
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if HeadphonesHintPolicy.shows(sources: recorder.sources, outputIsBuiltInSpeakers: playsThroughSpeakers,
                                          lastMacAudioSound: lastSound, now: context.date) {
                Label {
                    Text(RecordingSourceCopy.headphonesHint).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "headphones").font(.system(size: 12, weight: .medium))
                }
                .labelStyle(HintLabelStyle(spacing: 6))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(RecordingSourceCopy.headphonesHint)
                .accessibilityValue(RecordingSourceCopy.headphonesHint)
                .accessibilityIdentifier(AX.Recording.headphonesHint)
            }
        }
        .onChange(of: recorder.systemLevels.last) { _, level in
            lastSound = HeadphonesHintPolicy.lastSound(previous: lastSound, systemLevel: level ?? 0, now: .now)
        }
    }
}

/// Icon then text with a fixed gap, centred vertically (hint rows).
private struct HintLabelStyle: LabelStyle {
    var spacing: CGFloat = 8
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
            configuration.title
        }
    }
}

/// The live words (redesign §2.2), full width on the ground with no card and no header. Before the first words:
/// "Listening…" and one quiet line saying where it is transcribed; it goes with the first words. The words arrive a
/// word at a time at about speaking pace; the paragraph being spoken is in full ink (its newest, still-settling words
/// in secondary, then a blinking accent caret) and earlier paragraphs step back. It grows with the text up to the room
/// it is given, then keeps the newest lines in view while older ones fade out under its top edge.
private struct LiveTextArea: View {
    let text: TranscribeCore.LiveText
    let note: String?
    /// Show text at once and hold the caret still (Reduce Motion, UI tests).
    let steady: Bool
    /// "Transcribed on this iPhone. Speakers are separated when you stop."
    let hint: String

    @State private var contentHeight: CGFloat = 26
    @State private var viewportHeight: CGFloat = 0
    /// Words shown so far; nil until the area first appears (text already spoken is then shown at once).
    @State private var revealed: Int?

    /// Paragraphs kept on screen; older ones have scrolled away.
    static let visibleParagraphs = 12

    private var totalWords: Int { LiveTextLayout.wordCount(text) }
    private var overflows: Bool { viewportHeight > 0 && contentHeight > viewportHeight + 1 }

    var body: some View {
        Group {
            if let note {
                Text(note)
                    .font(DS.Typo.subheadline)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(AX.Recording.liveTextNote)
            } else {
                ScrollView {
                    LiveTextBody(paragraphs: paragraphs, steady: steady, hint: hint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(minHeight: 26, maxHeight: Swift.max(26, contentHeight))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .mask { TopFade(height: overflows ? 30 : 0) }
                .accessibilityHidden(true)
                .task(id: totalWords) { await reveal(upTo: totalWords) }
            }
        }
        .modifier(LiveCardAccessibility(hasNote: note != nil, spoken: spokenText))
    }

    private var paragraphs: [LiveParagraph] {
        let shown = steady ? totalWords : Swift.min(revealed ?? totalWords, totalWords)
        return LiveTextLayout.paragraphs(LiveTextLayout.revealing(text, words: shown)).suffix(Self.visibleParagraphs)
    }

    /// Shows the waiting words one at a time, faster when more are waiting.
    private func reveal(upTo total: Int) async {
        guard !steady else { return }
        var shown = Swift.min(revealed ?? total, total)
        revealed = shown
        while shown < total {
            try? await Task.sleep(for: .seconds(LiveTextLayout.revealInterval(backlog: total - shown)))
            guard !Task.isCancelled else { return }
            shown += 1
            revealed = shown
        }
    }

    /// VoiceOver reads everything recognised so far, not just the words shown.
    private var spokenText: String {
        let all = [text.confirmed, text.volatile].filter { !$0.isEmpty }.joined(separator: " ")
        return all.isEmpty ? "Live transcript. Listening" : "Live transcript. \(all)"
    }

    /// Fades the top `height` points to clear (lines scrolling away); fully opaque when `height` is 0.
    private struct TopFade: View {
        let height: CGFloat
        var body: some View {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: height)
                Color.black
            }
        }
    }

    /// The text is laid out only when it changes. The caret blinks through an animated `TextRenderer`, which
    /// redraws without re-laying out the text.
    private struct LiveTextBody: View {
        let paragraphs: [LiveParagraph]
        let steady: Bool
        let hint: String
        @State private var blink = 1.0

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                if paragraphs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        styled(Text("\(Text("Listening…").foregroundStyle(DS.Colour.ink))\(caret)"))
                        Text(hint)
                            .font(DS.Typo.subheadline)
                            .foregroundStyle(DS.Colour.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .transition(.opacity)
                }
                ForEach(paragraphs) { paragraph in
                    let isCurrent = paragraph.id == paragraphs.last?.id
                    styled(content(paragraph, isCurrent: isCurrent))
                        .opacity(isCurrent ? 1 : 0.5)
                }
            }
            .animation(steady ? nil : .easeOut(duration: 0.4), value: paragraphs.last?.id)
            .onAppear {
                guard !steady else { return }
                withAnimation(.linear(duration: 0.53).repeatForever(autoreverses: true)) { blink = 0 }
            }
        }

        private func styled(_ text: Text) -> some View {
            text
                .font(DS.Typo.transcript)
                .lineSpacing(DS.Typo.transcriptLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .textRenderer(CaretBlinkRenderer(opacity: steady ? 1 : blink))
        }

        private var caret: Text {
            Text(Self.caret)
                .foregroundStyle(DS.Colour.accent)
                .customAttribute(CaretAttribute())
        }

        private func content(_ paragraph: LiveParagraph, isCurrent: Bool) -> Text {
            let gap = !paragraph.confirmed.isEmpty && !paragraph.volatile.isEmpty ? " " : ""
            let confirmed = Text(paragraph.confirmed).foregroundStyle(DS.Colour.ink)
            let volatile = Text(gap + paragraph.volatile).foregroundStyle(DS.Colour.secondary)
            return isCurrent ? Text("\(confirmed)\(volatile)\(caret)") : Text("\(confirmed)\(volatile)")
        }

        /// 2 × 16 pt rounded caret with a 3 pt lead, standing on the baseline (so it never grows the line), drawn once
        /// as a template image so it can sit inside `Text`.
        static let caret: Image = Image(size: CGSize(width: 5, height: 16)) { ctx in
            ctx.fill(Path(roundedRect: CGRect(x: 3, y: 0, width: 2, height: 16), cornerRadius: 1, style: .circular), with: .color(.black))
        }
        .renderingMode(.template)
    }
}

/// Marks the caret run inside the live text.
private struct CaretAttribute: TextAttribute {}

/// Draws the live text and shows the caret run only in the "on" half of the blink.
private struct CaretBlinkRenderer: TextRenderer, Animatable {
    var opacity: Double
    var animatableData: Double {
        get { opacity }
        set { opacity = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        let caretOn = opacity >= 0.5
        for line in layout {
            for run in line where caretOn || run[CaretAttribute.self] == nil {
                ctx.draw(run)
            }
        }
    }
}

/// With live text the card is one element whose label carries the text; with a note, the note is its own element.
private struct LiveCardAccessibility: ViewModifier {
    let hasNote: Bool
    let spoken: String

    func body(content: Content) -> some View {
        if hasNote {
            content
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Live transcript")
                .accessibilityIdentifier(AX.Recording.liveTranscript)
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier(AX.Recording.liveTranscript)
        }
    }
}

/// The recording screen's ⋯ menu: this recording's Language and Tags…, and Discard recording…. A view of its own, so
/// it is not rebuilt with every tick of the elapsed time and every word of the live text: an open menu rebuilt under
/// the finger dropped the tap on its item.
private struct RecordingMoreMenu: View {
    @Environment(AppEnvironment.self) private var env
    let isStopping: Bool
    @Binding var showsTags: Bool
    @Binding var isConfirmingDiscard: Bool

    private var recorder: RecorderController { env.recorder }

    var body: some View {
        Menu {
            Picker(selection: Binding(get: { env.settings.language }, set: { env.settings.language = $0 })) {
                Text("Automatic").tag(LanguageHint.automatic)
                ForEach(Languages.parakeetV3, id: \.code) { language in
                    Text(language.name).tag(LanguageHint.language(language.code))
                }
            } label: {
                Label("Language", systemImage: "globe")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier(AX.Recording.Menu.language)
            Button("Tags…", systemImage: "face.smiling") { showsTags = true }
                .disabled(recorder.recordingID == nil)
                .accessibilityIdentifier(AX.Recording.Menu.tags)
            Divider()
            Button(CopyControl.title("Discard recording…", mac: "Discard Recording…"), systemImage: "trash", role: .destructive) {
                isConfirmingDiscard = true
            }
            .accessibilityIdentifier(AX.Recording.Menu.discard)
        } label: {
            #if os(macOS)
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
            #else
            Image(systemName: "ellipsis")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: DS.Size.toolbarButton, height: DS.Size.toolbarButton)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
            #endif
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .tint(DS.Colour.ink)
        .fixedSize()
        .disabled(isStopping || recorder.state == .stopping || !recorder.isActive)
        .help("More Options")
        .accessibilityLabel("More options")
        .accessibilityIdentifier(AX.Recording.moreButton)
    }
}
