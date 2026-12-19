import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Where the recording screen is drawn: its own window (the iPhone's cover, the Mac's Recording window) or the Mac
/// main window's detail pane (`MacRecordingPane`, `recording-in-place.md`).
enum RecordingPlacement { case window, pane }

/// The recording screen: a `fullScreenCover` on iPhone, its own Recording window on the Mac. Dark always (redesign of
/// 2026-12-16, `transcript-redesign.md` "Recording"; boards R-iPhone-Recording and R-Mac-Recording), in both the old
/// root and the new: an ink ground, a centre capsule with the red dot and the elapsed time, the chips (language, space,
/// tags), large live text with the newest words at the bottom, the note, and Pause, the record key (stop) and Mark.
/// Minimise (Hide on the Mac) dismisses it while the recording carries on (the new home's Now card, or the old
/// Library's live strip, then shows it); the key stops and saves it and shows its transcript. ⋯ offers Tags…,
/// Language, on the Mac Recording Source (disabled: it is set before recording), and Discard.
///
/// Glass build of 2026-12-19 (`recording-in-place.md`; boards M-Recording, M-PopOut, P-Recording): the same screen is
/// also the Mac main window's detail pane (`placement: .pane`, hosted by `MacRecordingPane`), where Pop Out takes
/// minimise's place and Chat (⌘J) opens the chat over the live text; the Mac's window adds Show in Transcribe. All
/// three controls are named under them on both platforms ("Pause" / "Resume", "Stop", "Mark" / "3 marks"). In the
/// pane the view never dismisses anything (a dismiss there would close the main window): the pane goes when the
/// recorder is idle, and a finished recording is handed to `recordingFinished`.
struct RecordingView: View {
    /// `.pane`: Pop Out replaces minimise and Chat is offered; `.window` on the Mac adds Show in Transcribe.
    let placement: RecordingPlacement
    /// The pane's Pop Out (moves the recording to the small window).
    let onPopOut: (() -> Void)?
    /// The pane's Chat (⌘J): opens or closes the chat over the live text.
    let onChat: (() -> Void)?
    let chatIsOpen: Bool

    init(placement: RecordingPlacement = .window, onPopOut: (() -> Void)? = nil, onChat: (() -> Void)? = nil,
         chatIsOpen: Bool = false) {
        self.placement = placement
        self.onPopOut = onPopOut
        self.onChat = onChat
        self.chatIsOpen = chatIsOpen
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var isStopping = false
    @State private var stopError: String?
    @State private var isConfirmingDiscard = false
    @State private var showsTags = false
    @State private var stopCount = 0
    /// Both mode on the Mac: the Mac's sound plays through its built-in speakers (checked every few seconds).
    @State private var playsThroughSpeakers = false
    @Environment(\.openURL) private var openURL
    /// Where a finished recording goes from the pane (set by `MacRecordingPane`). Nil: the router's `showTranscript`.
    @Environment(\.recordingFinished) private var recordingFinished
    /// The Mac window's "Show in Transcribe" (set by `MacRecordingWindow`). Nil: not offered.
    @Environment(\.recordingShowInApp) private var showInApp

    private var recorder: RecorderController { env.recorder }
    private var isPaused: Bool { if case .paused = recorder.state { true } else { false } }
    /// The recorder stops and saves on its own after a system end; this screen only shows the alert.
    /// In the pane the main window's own alert shows it (`MacRootView`), since the pane goes with the recording.
    private var systemStop: RecorderController.SystemStop? { recorder.systemStop }

    var body: some View {
        content
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Recording.screen)
            .onAppear { env.player.stop() }
            // Both mode: whether the Mac's sound plays through its speakers (the headphones hint). Polled, since the
            // user can plug headphones in mid-recording; nothing to check in the other modes or on the iPhone.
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
                if !active, !isStopping, recorder.systemEndReason == nil { close() }
            }
            .alert(systemStop.map { RecordingStatus.systemStopTitle($0.reason) } ?? "Recording stopped",
                   isPresented: Binding(get: { systemStop != nil && placement == .window },
                                    set: { if !$0 { recorder.acknowledgeSystemStop() } }),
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
            // Outside the dark environment: the tag picker keeps the app's own appearance.
            .sheet(isPresented: $showsTags) {
                if let id = recorder.recordingID {
                    TagPicker(mode: .apply(recordingID: id))
                }
            }
    }

    /// The screen itself, top to bottom. The live text takes the room that is left and never more, so the newest
    /// words are always on screen above the note and the controls.
    private var content: some View {
        VStack(spacing: 0) {
            topRow
                .padding(.horizontal, topRowInset)
            if showsSource {
                sourceBlock
                    .padding(.horizontal, RecordingLayout.textInset)
                    .frame(maxWidth: RecordingLayout.measure)
                    .padding(.top, 12)
            }
            RecordingChipsRow(isStopping: isStopping, alignment: chipsAlignment, showsTags: $showsTags)
                .padding(.horizontal, showsSource ? RecordingLayout.textInset : RecordingLayout.sideInset)
                .frame(maxWidth: RecordingLayout.measure)
                .padding(.top, showsSource ? 8 : 14)
            LiveTextSection()
                .padding(.horizontal, RecordingLayout.textInset)
                .padding(.top, RecordingLayout.liveTop)
                .frame(maxWidth: RecordingLayout.measure)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .layoutPriority(1)
            Text(RecordingScreen.note(env.copy.platform))
                .recordingFont(13, mac: 12, relativeTo: .footnote)
                .foregroundStyle(RecordingDarkPalette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, RecordingLayout.textInset)
                .padding(.top, RecordingLayout.noteTop)
                .accessibilityIdentifier(AX.Recording.note)
            controls
                .padding(.top, RecordingLayout.controlsTop)
                .padding(.bottom, showsShowInApp ? 8 : RecordingLayout.controlsBottom)
            if showsShowInApp, let showInApp {
                DarkPillButton(title: RecordingPlacementCopy.showInApp, systemImage: "macwindow",
                               help: RecordingPlacementCopy.showInAppHelp) { showInApp() }
                    .padding(.bottom, RecordingLayout.controlsBottom)
                    .accessibilityIdentifier(AX.RecordingPane.showInApp)
            }
        }
        .padding(.top, topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.container, edges: .bottom)
        .background(RecordingDarkPalette.background.ignoresSafeArea())
        .repeatingToast(recorder.lastMarkAt.map { "Moment marked \(DisplayFormat.duration($0))" },
                        systemImage: "bookmark.fill", trigger: recorder.marks.count, id: AX.Recording.markToast,
                        topPadding: 60)   // below the status row, so the capsule stays readable
        .sensoryFeedback(.impact(weight: .light), trigger: recorder.marks.count)
        #if os(iOS)
        .sensoryFeedback(.stop, trigger: stopCount)
        #endif
    }

    private var chipsAlignment: HorizontalAlignment {
        #if os(macOS)
        .leading
        #else
        .center
        #endif
    }

    /// The top row's side inset: the pane's own (board M-Recording), else the window's.
    private var topRowInset: CGFloat {
        #if os(macOS)
        placement == .pane ? RecordingLayout.paneSideInset : RecordingLayout.sideInset
        #else
        RecordingLayout.sideInset
        #endif
    }

    /// The gap above the top row: the pane's own (board M-Recording), else the window's.
    private var topInset: CGFloat {
        #if os(macOS)
        placement == .pane ? RecordingLayout.paneTopInset : RecordingLayout.topInset
        #else
        RecordingLayout.topInset
        #endif
    }

    // MARK: Top row

    /// The window: minimise (Hide on the Mac), the status capsule centred, ⋯. The pane (board M-Recording): Pop Out,
    /// Chat and the status capsule from the leading edge, ⋯ at the trailing edge.
    @ViewBuilder private var topRow: some View {
        switch placement {
        case .window:
            HStack(spacing: 0) {
                DarkRoundButton(systemImage: "chevron.down", diameter: RecordingLayout.topButton,
                                symbolSize: RecordingLayout.topSymbol,
                                label: title("Minimise recording", mac: "Hide recording window")) { close() }
                    .accessibilityIdentifier(AX.Recording.minimiseButton)
                Spacer(minLength: 8)
                RecordingStatusCapsule()
                Spacer(minLength: 8)
                RecordingMoreMenu(isStopping: isStopping, showsTags: $showsTags, isConfirmingDiscard: $isConfirmingDiscard)
            }
        case .pane:
            HStack(spacing: 8) {
                if let onPopOut {
                    DarkPillButton(title: RecordingPlacementCopy.popOut, systemImage: "pip.exit",
                                   help: RecordingPlacementCopy.popOutHelp, action: onPopOut)
                        .accessibilityIdentifier(AX.RecordingPane.popOut)
                }
                if let onChat {
                    DarkPillButton(title: LiveChatCopy.button, systemImage: "bubble.left", isOn: chatIsOpen,
                                   keys: LiveChatCopy.buttonKey,
                                   help: chatIsOpen ? RecordingPlacementCopy.hideChatHelp
                                                    : RecordingPlacementCopy.showChatHelp,
                                   action: onChat)
                        .accessibilityValue(chatIsOpen ? "open" : "closed")
                        .accessibilityIdentifier(AX.RecordingPane.chat)
                }
                // A small window keeps the dot and the time rather than "Re… …".
                ViewThatFits(in: .horizontal) {
                    RecordingStatusCapsule()
                    RecordingStatusCapsule(showsTitle: false)
                }
                Spacer(minLength: 8)
                RecordingMoreMenu(isStopping: isStopping, showsTags: $showsTags, isConfirmingDiscard: $isConfirmingDiscard)
            }
        }
    }

    /// "Show in Transcribe" under the controls: the Mac's Recording window only, and only where its host offers it.
    private var showsShowInApp: Bool { placement == .window && showInApp != nil }

    // MARK: Source, meters and notes (Mac)

    /// What this recording captures, the Both mode's two captioned meters and its notes. The iPhone records the
    /// microphone only and shows none of it.
    @ViewBuilder private var sourceBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(RecordingSourceCopy.sourceLine(recorder.sources))
                .recordingFont(15, mac: 13, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(RecordingDarkPalette.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(RecordingSourceCopy.sourceLine(recorder.sources))
                .accessibilityValue(RecordingSourceCopy.sourceLine(recorder.sources))
                .accessibilityIdentifier(AX.Recording.source)
            if recorder.sources == .both {
                VStack(spacing: 8) {
                    SourceMeterRow(caption: RecordingSourceCopy.micMeterCaption,
                                   symbol: RecordingSourceCopy.symbol(.microphone), stream: .microphone,
                                   id: AX.Recording.levelMeterMic)
                    SourceMeterRow(caption: RecordingSourceCopy.macAudioMeterCaption,
                                   symbol: RecordingSourceCopy.symbol(.macAudio), stream: .macAudio,
                                   id: AX.Recording.levelMeterMacAudio)
                }
                HeadphonesHint(playsThroughSpeakers: playsThroughSpeakers)
            }
            if let note = RecordingSourceCopy.note(recorder.notice, sources: recorder.sources) {
                macAudioNote(note, offersSettings: recorder.notice == .systemAudioSilent)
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
            .recordingFont(13, mac: 12, relativeTo: .footnote)
            .foregroundStyle(offersSettings ? DS.Colour.warningText : RecordingDarkPalette.secondaryText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityValue(text)
            .accessibilityIdentifier(AX.Recording.macAudioNote)
            if offersSettings {
                LinkButton(RecordingSourceCopy.openPrivacySettings, font: DS.Typo.meta.weight(.semibold)) {
                    openURL(Platform.macAudioSettingsURL)
                }
                // Under the note's words: past its symbol's column and the gap.
                .padding(.leading, RecordingLayout.hintIcon + 6)
                .accessibilityIdentifier(AX.Recording.macAudioNoteOpenSettings)
            }
        }
    }

    // MARK: Controls

    /// Pause, the record key (stop) and Mark, each named under it on both platforms (glass build of 2026-12-19):
    /// "Pause" / "Resume", "Stop" (the Mac adds its key, ⌘.), "Mark" / "3 marks".
    private var controls: some View {
        HStack(alignment: .top, spacing: RecordingLayout.controlsSpacing) {
            captioned(RecordingScreen.pauseCaption(isPaused: isPaused), id: nil, isKey: false) {
                DarkRoundButton(systemImage: isPaused ? "play.fill" : "pause.fill", diameter: RecordingLayout.sideButton,
                                symbolSize: RecordingLayout.sideSymbol,
                                label: isPaused ? "Resume recording" : "Pause recording") {
                    Task { isPaused ? await recorder.resume() : await recorder.pause() }
                }
                .disabled(recorder.state == .starting || isStopping)
                .accessibilityIdentifier(AX.Recording.pauseButton)
            }
            captioned(RecordingScreen.stopCaption, id: nil, isKey: true) {
                RecordKey(mode: keyMode, size: keySize, levels: recorder, label: keyLabel,
                          levelsAccessibilityID: levelsAccessibilityID,
                          buttonAccessibilityID: AX.Recording.stopButton) { stop() }
                    .disabled(isStopping || recorder.systemEndReason != nil)
            }
            captioned(RecordingScreen.markCaption(recorder.marks.count),
                      id: recorder.marks.isEmpty ? nil : AX.Recording.markCount, isKey: false) {
                DarkRoundButton(systemImage: "bookmark", diameter: RecordingLayout.sideButton,
                                symbolSize: RecordingLayout.sideSymbol, label: "Mark this moment") {
                    Task { await recorder.markMoment() }
                }
                .disabled(recorder.state == .starting || isStopping)
                .accessibilityIdentifier(AX.Recording.markButton)
            }
        }
    }

    /// A control with its caption under it. The caption is read by VoiceOver only when it says more than the control
    /// (the mark count): `id` is then its test id. A side button is centred on the key (not the button and its
    /// caption). The key's caption is ink-white and, on the Mac, followed by its key.
    private func captioned<Control: View>(_ caption: String, id: String?, isKey: Bool,
                                          @ViewBuilder control: () -> Control) -> some View {
        VStack(spacing: 4) {
            control()
            HStack(spacing: 5) {
                Text(caption)
                    .recordingFont(12, mac: 11, weight: isKey ? .semibold : .regular, relativeTo: .caption)
                    .foregroundStyle(isKey ? RecordingDarkPalette.text : RecordingDarkPalette.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityHidden(id == nil)
                    .modifier(OptionalID(id: id))
                #if os(macOS)
                if isKey {
                    KeyCap(RecordingPlacementCopy.stopKey, onDark: true)
                        .accessibilityHidden(true)
                }
                #endif
            }
        }
        .padding(.top, isKey ? 0 : (keyHit - RecordingLayout.sideButton) / 2)
    }

    private var keySize: RecordKey.Size {
        #if os(macOS)
        .window
        #else
        .hero
        #endif
    }

    /// The key's hit size (`RecordKey.Size`): hero 84, window 64.
    private var keyHit: CGFloat {
        #if os(macOS)
        64
        #else
        84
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
                    close()
                }
            }
        }
    }

    /// Deletes what was recorded so far; the screen closes itself when the recorder goes idle.
    private func discard() {
        Task { await recorder.discard() }
    }

    /// Dismisses the cover and shows the transcript (or just the Library if nothing was saved). In the pane the host
    /// shows it (`recordingFinished`), and nothing is dismissed.
    private func finish(with id: UUID?) {
        close()
        if placement == .pane, let recordingFinished {
            recordingFinished(id)
        } else if let id {
            router.showTranscript(id, replacingPath: true)
        }
    }

    /// Closes the recording screen: the iPhone's cover, the Mac's Recording window. Never in the pane, where a
    /// dismiss would close the main window; the pane goes by itself when the recorder is idle.
    private func close() {
        guard placement == .window else { return }
        dismiss()
    }

    private func title(_ phone: String, mac: String) -> String { CopyControl.title(phone, mac: mac) }
}

extension EnvironmentValues {
    /// The pane's host takes a finished recording (its id, or nil when nothing was saved) and shows its transcript.
    @Entry var recordingFinished: (@MainActor (UUID?) -> Void)? = nil
    /// The Mac Recording window's host moves the recording into the main window ("Show in Transcribe").
    @Entry var recordingShowInApp: (@MainActor () -> Void)? = nil
}

/// The words of record in place (Mac; glass build of 2026-12-19).
enum RecordingPlacementCopy {
    static let popOut = "Pop Out"
    static let popOutHelp = "Move the recording to its own small window"
    static let showInApp = "Show in Transcribe"
    static let showInAppHelp = "Show the recording in the main window"
    static let showChatHelp = "Chat about what has been said so far (⌘J)"
    static let hideChatHelp = "Hide chat (⌘J)"
    /// Stop Recording's key in the Record menu.
    static let stopKey = "⌘."
}

/// Sets an accessibility identifier only when there is one.
private struct OptionalID: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

/// The centre capsule: the red dot (pulsing while live), "Recording" (or "Paused", …) and the elapsed time. A view of
/// its own, so only it is rebuilt with every tick of the elapsed time.
private struct RecordingStatusCapsule: View {
    var showsTitle = true
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let recorder = env.recorder
        HStack(spacing: 6) {
            PulsingRecordDot(isPulsing: RecordingStatus.isLive(recorder.state))
            if showsTitle {
                Text(RecordingStatus.title(recorder.state, sources: recorder.sources))
                    .recordingFont(15, mac: 13, weight: .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(DisplayFormat.duration(recorder.elapsed))
                .recordingFont(15, mac: 13, weight: .medium, relativeTo: .subheadline)
                .monospacedDigit()
                .accessibilityLabel(DisplayFormat.duration(recorder.elapsed))
                .accessibilityIdentifier(AX.Recording.elapsed)
        }
        .foregroundStyle(RecordingDarkPalette.text)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(minHeight: RecordingLayout.statusHeight)
        .background(Capsule().fill(RecordingDarkPalette.chipFill))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RecordingStatus.accessibilityLabel(recorder.state, elapsed: recorder.elapsed, sources: recorder.sources))
        .accessibilityIdentifier(AX.Recording.statusCapsule)
    }
}

/// One captioned meter of a Both recording: its source's symbol, "Microphone" or "Mac audio" and 16 segments
/// (R-Mac-Recording; the symbol from board M-Recording, in the hints' symbol column so every row's words start on one
/// line). Only this view reads its 20 Hz levels.
private struct SourceMeterRow: View {
    enum Stream { case microphone, macAudio }
    let caption: String
    let symbol: String
    let stream: Stream
    let id: String
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let levels = stream == .microphone ? env.recorder.levels : env.recorder.systemLevels
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: RecordingLayout.hintIcon)
                Text(caption)
                    .recordingFont(12, mac: 12, relativeTo: .caption)
                    .frame(width: 76, alignment: .leading)
            }
            .foregroundStyle(RecordingDarkPalette.secondaryText)
            SegmentMeter(lit: RecordingScreen.litSegments(Array(levels.suffix(3))))
                .frame(maxWidth: .infinity)
        }
        .frame(minHeight: 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption) level")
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
                .recordingFont(13, mac: 12, relativeTo: .footnote)
                .foregroundStyle(RecordingDarkPalette.secondaryText)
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

/// Icon then text with a fixed gap, centred vertically (hint rows). The icon is centred in a column of one width
/// (`RecordingLayout.hintIcon`), so the words of the hints and of the meter captions start on one line.
private struct HintLabelStyle: LabelStyle {
    var spacing: CGFloat = 8
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) {
            configuration.icon
                .frame(width: RecordingLayout.hintIcon)
            configuration.title
        }
    }
}

/// The live words and their note, reading the recorder itself so the rest of the screen is not rebuilt with every
/// word. Paused: no caret.
private struct LiveTextSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let recorder = env.recorder
        LiveTextArea(text: recorder.liveText, note: recorder.liveTextNote,
                     steady: reduceMotion || env.config.uiTesting,
                     showsCaret: !isPausedAtAll(recorder.state),
                     id: AX.Recording.liveText)
    }

    private func isPausedAtAll(_ state: RecorderController.State) -> Bool {
        if case .paused = state { return true }
        return false
    }
}

/// The live words (R-iPhone-Recording), full width on the ink ground: 26 pt medium on a 35 pt line (Mac 18 on 26),
/// bottom-aligned, newest at the bottom. Before the first words: "Listening…" and the caret. The words arrive a word
/// at a time at about speaking pace; the paragraph being spoken is white (its newest, still-settling words dimmer,
/// then the red caret) and earlier paragraphs dim to 72 % white. It grows with the text up to the room it is given,
/// then keeps the newest lines in view while older ones fade out under its top edge. Display only: no speaker labels.
private struct LiveTextArea: View {
    let text: TranscribeCore.LiveText
    let note: String?
    /// Show text at once and hold the caret still (Reduce Motion, UI tests).
    let steady: Bool
    /// The red caret after the newest word (off while paused).
    let showsCaret: Bool
    /// `recording.liveText` (new root) or `recording.liveTranscript` (old root).
    let id: String

    @State private var contentHeight: CGFloat = 35
    @State private var viewportHeight: CGFloat = 0
    @State private var position = ScrollPosition(edge: .bottom)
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
                    .recordingFont(17, mac: 14, weight: .medium, relativeTo: .body)
                    .foregroundStyle(RecordingDarkPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(AX.Recording.liveTextNote)
            } else {
                ScrollView {
                    LiveTextBody(paragraphs: paragraphs, steady: steady, showsCaret: showsCaret)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(minHeight: 26, maxHeight: Swift.max(26, contentHeight))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .scrollPosition($position)
                // The room for it changed (a chip row, the window): the newest words stay in view.
                .onChange(of: viewportHeight) { position.scrollTo(edge: .bottom) }
                .mask { TopFade(height: overflows ? 30 : 0) }
                .accessibilityHidden(true)
                .task(id: totalWords) { await reveal(upTo: totalWords) }
            }
        }
        .modifier(LiveCardAccessibility(hasNote: note != nil, spoken: spokenText, id: id))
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
        let showsCaret: Bool
        @State private var blink = 1.0

        var body: some View {
            VStack(alignment: .leading, spacing: Self.paragraphSpacing) {
                if paragraphs.isEmpty {
                    styled(showsCaret
                           ? Text("\(Text("Listening…").foregroundStyle(RecordingDarkPalette.olderText))\(caret)")
                           : Text("Listening…").foregroundStyle(RecordingDarkPalette.olderText))
                        .transition(.opacity)
                }
                ForEach(paragraphs) { paragraph in
                    let isCurrent = paragraph.id == paragraphs.last?.id
                    styled(content(paragraph, isCurrent: isCurrent))
                }
            }
            .animation(steady ? nil : .easeOut(duration: 0.4), value: paragraphs.last?.id)
            .onAppear {
                guard !steady else { return }
                withAnimation(.linear(duration: 0.53).repeatForever(autoreverses: true)) { blink = 0 }
            }
        }

        /// 10 pt between paragraphs (Mac 6), as the boards.
        #if os(macOS)
        static let paragraphSpacing: CGFloat = 6
        #else
        static let paragraphSpacing: CGFloat = 10
        #endif

        private func styled(_ text: Text) -> some View {
            text
                .recordingFont(RecordingDarkPalette.liveTextSize, mac: RecordingDarkPalette.liveTextSize,
                               weight: .medium, relativeTo: .title)
                .tracking(-0.2)
                .lineSpacing(RecordingDarkPalette.liveLineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .textRenderer(CaretBlinkRenderer(opacity: steady ? 1 : blink))
        }

        private var caret: Text {
            Text(Self.caret)
                .foregroundStyle(RecordingDarkPalette.record)
                .customAttribute(CaretAttribute())
        }

        /// The current paragraph: settled words white, still-settling words dimmer, then the caret. Earlier
        /// paragraphs: 72 % white.
        private func content(_ paragraph: LiveParagraph, isCurrent: Bool) -> Text {
            let gap = !paragraph.confirmed.isEmpty && !paragraph.volatile.isEmpty ? " " : ""
            guard isCurrent else {
                return Text(paragraph.confirmed + gap + paragraph.volatile).foregroundStyle(RecordingDarkPalette.olderText)
            }
            let confirmed = Text(paragraph.confirmed).foregroundStyle(RecordingDarkPalette.text)
            let volatile = Text(gap + paragraph.volatile).foregroundStyle(RecordingDarkPalette.tentativeText)
            return showsCaret ? Text("\(confirmed)\(volatile)\(caret)") : Text("\(confirmed)\(volatile)")
        }

        /// The board's caret: a rounded bar 4 pt after the last word, 3 × 26 pt (Mac 2 × 18 after 3 pt), standing on
        /// the baseline a little below it, drawn once as a template image so it can sit inside `Text`.
        #if os(macOS)
        static let caret: Image = Image(size: CGSize(width: 5, height: 18)) { ctx in
            ctx.fill(Path(roundedRect: CGRect(x: 3, y: 0, width: 2, height: 18), cornerRadius: 1, style: .circular),
                     with: .color(.black))
        }
        .renderingMode(.template)
        #else
        static let caret: Image = Image(size: CGSize(width: 7, height: 26)) { ctx in
            ctx.fill(Path(roundedRect: CGRect(x: 4, y: 0, width: 3, height: 26), cornerRadius: 1.5, style: .circular),
                     with: .color(.black))
        }
        .renderingMode(.template)
        #endif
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

/// With live text the area is one element whose label carries the text; with a note, the note is its own element.
private struct LiveCardAccessibility: ViewModifier {
    let hasNote: Bool
    let spoken: String
    let id: String

    func body(content: Content) -> some View {
        if hasNote {
            content
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Live transcript")
                .accessibilityIdentifier(id)
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier(id)
        }
    }
}

/// The recording screen's ⋯ menu: Tags…, this recording's Language, on the Mac Recording Source (disabled: the source
/// is set before recording), and Discard Recording…. A view of its own, so it is not rebuilt with every tick of the
/// elapsed time and every word of the live text: an open menu rebuilt under the finger dropped the tap on its item.
private struct RecordingMoreMenu: View {
    @Environment(AppEnvironment.self) private var env
    let isStopping: Bool
    @Binding var showsTags: Bool
    @Binding var isConfirmingDiscard: Bool

    private var recorder: RecorderController { env.recorder }

    var body: some View {
        Menu {
            // A beat later: a sheet asked for while the menu closes did not show on the Mac's recording window (G4).
            Button("Tags…", systemImage: "face.smiling") { DispatchQueue.main.async { showsTags = true } }
                .disabled(recorder.recordingID == nil)
                .accessibilityIdentifier(AX.Recording.Menu.tags)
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
            #if os(macOS)
            // What this recording captures; the source is chosen before recording (every source control is
            // disabled while recording, `mac-audio.md`).
            Picker(selection: .constant(recorder.sources)) {
                ForEach(CaptureSources.allCases, id: \.self) { source in
                    Text(RecordingSourceCopy.title(source)).tag(source)
                }
            } label: {
                Label("Recording Source", systemImage: RecordingSourceCopy.symbol(recorder.sources))
            }
            .pickerStyle(.menu)
            .disabled(true)
            .accessibilityIdentifier(AX.Recording.Menu.source)
            #endif
            Divider()
            Button(CopyControl.title("Discard recording…", mac: "Discard Recording…"), systemImage: "trash", role: .destructive) {
                isConfirmingDiscard = true
            }
            .accessibilityIdentifier(AX.Recording.Menu.discard)
        } label: {
            DarkRoundFace(systemImage: "ellipsis", diameter: RecordingLayout.topButton,
                          symbolSize: RecordingLayout.topSymbol)
        }
        .menuStyle(.button)
        .buttonStyle(DarkPressStyle())
        .menuIndicator(.hidden)
        .tint(RecordingDarkPalette.text)
        .fixedSize()
        .disabled(isStopping || recorder.state == .stopping || !recorder.isActive)
        .help("More Options")
        .accessibilityLabel("More options")
        .accessibilityIdentifier(AX.Recording.moreButton)
    }
}
