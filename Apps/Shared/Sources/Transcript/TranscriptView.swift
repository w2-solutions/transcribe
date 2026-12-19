import Combine
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript screen (redesign §2.3), shared by the iPhone (pushed) and the Mac (the detail column). One view
/// that changes with the recording's stage:
/// - processing (queued…matching) and capturing: speaker-less paragraphs with the processing panel (or its collapsed
///   pill); when the stage reaches ready the panel stays 0.8 s, then goes.
/// - ready and failed: the header (speakers, the "Is this Karan?" line, tags; the failed or no-speech card), then the
///   turns on the plain ground. Tapping a turn plays from it, the list follows playback until the user scrolls, and
///   "Back to now" brings the playing turn back. The bottom slot holds the player, or the audio banner when the audio
///   is not on this device. Copy is at the top right, beside ⋯.
struct TranscriptView: View {
    let recordingID: UUID
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.transcriptPlaybackStarted) private var playbackStarted
    /// The Mac's inspector (glass build of 2026-12-19), open or closed and at its tab across recordings
    /// (`MacSelection.inspector`; its Chat tab is the old `chatOpen`); nil on the iPhone, whose chat sheet is this
    /// view's own (`showsChat`), and on a Mac root that hands none (`ownInspector` then).
    @Environment(\.transcriptInspector) private var inspectorBinding
    /// The window has room for the inspector beside the transcript; without it only Chat shows, floating over the pane.
    @Environment(\.transcriptInspectorFits) private var inspectorFits
    /// The Mac's "Open Settings" under a chat whose model is not set up: Settings at its Models pane.
    @Environment(\.transcriptOpenSummariesSettings) private var openSummariesSettings
    @Query private var matches: [Recording]
    @Query private var profiles: [VoiceProfile]
    @Query private var allTags: [Folder]

    @State private var cache = DocumentCache()
    @State private var exports = ExportCache()
    @State private var panelCollapsed = false
    @State private var panelHeight: CGFloat = 470
    @State private var completing = false
    // Find in transcript
    @State private var isSearching = false
    @State private var query = ""
    @State private var hitIndex = 0
    @State private var searchFocusRequest = 0
    /// False when Find was opened from a Library search result: the field shows the keyword without the keyboard.
    @State private var findTakesFocus = true
    // Feedback
    @State private var toast: String?
    @State private var didCopy = false
    @State private var copyGeneration = 0
    @State private var errorMessage: String?
    // Rename, delete, tags, export
    /// The title is being renamed in place (`TranscriptHeadline`).
    @State private var isEditingTitle = false
    @State private var isConfirmingDelete = false
    @State private var showsTagSheet = false
    @State private var showsTagPopover = false
    /// Share with… (`sharing-ui.md` "Share sheet"): the Copy menu (iPhone), the toolbar (Mac) and the sharing line.
    @State private var shareRequest: ShareRequest?
    /// A tag chip's Remove Tag that takes a copy from someone, asked first.
    @State private var untagging: UntagQuestion?
    @State private var isExporting = false
    @State private var exportItem: TranscriptExport?
    // Playback: tap to play, follow, Back to now
    @State private var follow = FollowPlayback()
    @State private var playingTurn: Int?
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var scroll = ScrollBookkeeping()
    @State private var flashTurn: Int?
    @State private var flashCount = 0
    /// V13: the section being named (after Start Section Here, or Rename…), and a section to scroll to once the turns
    /// are on screen (a result found by a section's tag).
    @State private var renamingSection: SectionRename?
    @State private var sectionJump: Double?
    @State private var slotPulse = 0
    // Chat (`summaries-ui.md` "Decisions: chat UI"): made when the panel first opens, kept while this view lives (the
    // iPhone's sheet can close and open again), never saved.
    @State private var chat: TranscriptChat?
    /// iPhone: the chat sheet shows.
    @State private var showsChat = false
    /// iPhone: the sheet's height; a time in an answer that plays sets it to medium (O2), so the playing turn shows.
    @State private var chatDetent: PresentationDetent = .medium
    /// iPhone: a presentation from the transcript waiting for the chat sheet to close (one sheet at a time).
    @State private var afterChat: (() -> Void)?

    // The redesign of 2026-12-16 (`transcript-redesign.md`, tranche 2.6; new home only unless said otherwise).
    /// iPhone: the in-content title has scrolled under the bar, so the bar shows the title.
    @State private var headlineHidden = false
    /// The space control (a sheet on the iPhone, a popover on the Mac) and its reason line, worked out when it opens.
    @State private var showsSpaceSheet = false
    @State private var spaceExplanation: SpaceFiling.Explanation = .notInSpace
    /// Discard Voice… waiting for its confirmation.
    @State private var discarding: TranscriptChip?
    /// Play Karan's turns: only that speaker's turns play until it ends, a turn is tapped, the player seeks, or × .
    @State private var playFilterKey: SpeakerKey?
    @State private var playFilterName = ""

    // The glass build of 2026-12-19 (`transcript-redesign.md` "Glass build").
    /// Mac: the inspector's state when the root hands no binding (closed until asked for).
    @State private var ownInspector = TranscriptInspectorState(isOpen: false)
    /// Mac: the voice being named in W6's popover on the people chips (a chip's or a turn name's Name action).
    /// Change Speaker… and the ask row's No keep the sheet.
    @State private var namingPopover: NameSpeakerContext?
    /// The same popover opened from a turn's name: it hangs on that turn (`namingTurn`), where the pointer is.
    @State private var turnNamingPopover: NameSpeakerContext?
    @State private var namingTurn: UUID?
    /// Mac: counts the times the Chat tab was opened while this transcript showed; its field takes the focus on each.
    @State private var chatFocusRequest = 0

    init(recordingID: UUID) {
        self.recordingID = recordingID
        _matches = Query(filter: #Predicate<Recording> { $0.id == recordingID })
    }

    var body: some View {
        Group {
            if let recording = matches.first, !GoneModels.isGone(recording) {
                content(recording)
            } else {
                // Deleted while on screen (by sync from another device): `GoneModelObserver` pops this screen.
                #if os(macOS)
                Color.clear.macTranscriptPane(showsInspector: false, toolbar: { EmptyView() }, inspector: { EmptyView() })
                #else
                Color.clear.screenBackground()
                #endif
            }
        }
        .toast(toast, systemImage: "checkmark", id: AX.Transcript.copiedToast)
        // While on screen this transcript shows the feedback for copies of its recording made anywhere (the Library
        // row, the Mac's menu commands) and takes the Mac's export and find requests.
        .onAppear {
            TranscriptCommands.transcriptAppeared(recordingID)
            // Opened from a Library search with a keyword on: Find shows it at its first match (round 3).
            if let start = TranscriptCommands.takePendingSection(recordingID) { sectionJump = start }
            if let text = TranscriptCommands.takePendingFind(recordingID) {
                Task { @MainActor in
                    await Task.yield()
                    openFind(text: text)
                }
            }
        }
        .onDisappear {
            TranscriptCommands.transcriptDisappeared(recordingID)
            // Leaving the transcript (or, on the Mac, choosing another recording) stops an answer being made.
            chat?.stop()
            // A `chat:<ref>` request is used at most once: left before the recording was ready, a later opening never
            // shows the chat unasked.
            if router.chatRequest == recordingID { router.chatRequest = nil }
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        // Every copy of this transcript (the Copy control, ⇧⌘C and ⌥⇧⌘C on the Mac) gives the same feedback here.
        .onReceive(NotificationCenter.default.publisher(for: TranscriptCommands.didCopy)) { note in
            guard (note.object as? UUID) == recordingID, let style = note.userInfo?["style"] as? TranscriptCopy.Style
            else { return }
            showCopied(style)
        }
        .onReceive(NotificationCenter.default.publisher(for: TranscriptCommands.exportRequest)) { note in
            guard (note.object as? UUID) == recordingID, let recording = matches.first else { return }
            startExport(recording)
        }
        .onReceive(NotificationCenter.default.publisher(for: TranscriptCommands.sectionRequest)) { note in
            guard note.object as? UUID == recordingID, let start = note.userInfo?["start"] as? Double else { return }
            sectionJump = start
        }
        .alert(SectionCopy.renameTitle, isPresented: Binding(get: { renamingSection != nil },
                                                             set: { if !$0 { renamingSection = nil } })) {
            TextField(SectionCopy.nameField, text: Binding(get: { renamingSection?.text ?? "" },
                                                          set: { renamingSection?.text = $0 }))
                .accessibilityIdentifier(AX.Transcript.Section.renameField)
            Button("Cancel", role: .cancel) { renamingSection = nil }
            Button("Save") { commitSectionRename() }
        }
        .onReceive(NotificationCenter.default.publisher(for: TranscriptCommands.findRequest)) { note in
            guard (note.object as? UUID) == recordingID else { return }
            if let text = note.userInfo?["text"] as? String { openFind(text: text) } else { openFind() }
        }
        .onReceive(NotificationCenter.default.publisher(for: TranscriptCommands.renameRequest)) { note in
            guard (note.object as? UUID) == recordingID else { return }
            isEditingTitle = true
        }
        .onReceive(NotificationCenter.default.publisher(for: TranscriptCommands.tagsRequest)) { note in
            guard (note.object as? UUID) == recordingID else { return }
            // Anchored to "Add tag" while it is on screen (the pinned header, or the inspector's Info tab); otherwise
            // the sheet (as ⋯ Tags…).
            #if os(macOS)
            if macTagsLineOnScreen { showsTagPopover = true } else { showsTagSheet = true }
            #else
            showsTagSheet = true
            #endif
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ recording: Recording) -> some View {
        let state = TranscriptViewState(recording: recording, document: cache.document(recording.transcriptData),
                                        profileNames: profileNames)
        let isProcessingLayout = state.phase == .processing || state.phase == .capturing || completing
        // Where the audio is (§3.5): here, downloading, in iCloud, or only on the device that recorded it. Reading it
        // observes audio sync's `revision`, so the player appears when a download lands while this screen is open.
        let audio = env.audioState(recording)
        let citations = ChatCitationContext(
            duration: recording.duration,
            // Times in answers play only with the audio here and no recording running.
            linked: ChatCitations.isLinked(canPlay: audio.canPlay, recorderActive: env.recorder.isActive),
            audioURL: audioURL(recording),
            playAt: { t in playAt(t, recording: recording, state: state, audio: audio) })
        Group {
            if isProcessingLayout {
                processingShell(recording, state, audio: audio)
            } else {
                ready(recording, state, audio: audio)
            }
        }
        // The header draws `TranscriptHeadline` (one tap renames); the navigation title still names the screen for the
        // back button, the Window menu and VoiceOver's screen change.
        .navigationTitle(recording.displayTitle)
        .macWindowTitle(recording.displayTitle, subtitle: subtitle(recording))
        .inlineNavigationTitle()
        #if os(iOS)
        .toolbar { toolbar(recording, state, audio: audio, processing: isProcessingLayout) }
        #endif
        .onChange(of: recordingID) { isEditingTitle = false }
        .confirmationDialog(env.copy.deleteTranscriptTitle, isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button(CopyControl.title("Delete recording", mac: "Delete Recording"), role: .destructive) { delete(recording) }
                .accessibilityIdentifier(AX.Transcript.Menu.deleteConfirm)
            Button("Cancel", role: .cancel) {}
        } message: {
            // The people who lose their copy of it (`sharing-ui.md` "Removals that ask").
            Text(env.copy.deleteTranscriptMessage
                 + (isConfirmingDelete ? SharingAsks.deleteSuffix(env, recordingIDs: [recordingID]) : ""))
        }
        .sheet(isPresented: $showsTagSheet) { TagPicker(mode: .apply(recordingID: recordingID)) }
        #if os(iOS)
        // The space control (new home): a sheet here; the Mac's is a popover from the title block.
        .sheet(isPresented: $showsSpaceSheet) { spaceSheet(recording) }
        #endif
        // Discard Voice… (new home's chip menu): confirmed first.
        .confirmationDialog(discarding.map { TranscriptChips.discardTitle($0.name) } ?? "",
                            isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                            titleVisibility: .visible) {
            Button(TranscriptChips.discardButton, role: .destructive) {
                if let chip = discarding { discard(chip) }
                discarding = nil
            }
            .accessibilityIdentifier(AX.Transcript.discardConfirm)
            Button("Cancel", role: .cancel) { discarding = nil }
        } message: {
            Text(discarding.map { TranscriptChips.discardMessage($0.name) } ?? "")
        }
        #if os(macOS)
        // The Mac pane (glass build of 2026-12-19): the toolbar groups in the top strip (Share, Copy, ⋯, then the
        // inspector toggle), the transcript on the white pane, and the glass inspector beside it (Summary, Info, Chat),
        // or over its trailing edge when the window has no room beside it.
        .macTranscriptPane(showsInspector: inspectorShown(processing: isProcessingLayout),
                           overlaysInspector: !inspectorFits) {
            macToolbar(recording, state, audio: audio, processing: isProcessingLayout)
        } inspector: {
            macInspector(recording, state, audio: audio, citations: citations)
        }
        #endif
        .shareWithSheet($shareRequest)
        // A tag chip's Remove tag that takes a copy from someone: a dialog, as Delete's.
        .untagQuestion($untagging, dialog: true) { q in
            perform { try env.store.removeTag(q.tagID, fromRecording: q.recordingID) }
        }
        .modifier(ChatPresentation(chat: chat, showsChat: $showsChat,
                                   macShown: inspector.wrappedValue.showsChat, macFocusRequest: $chatFocusRequest,
                                   detent: $chatDetent, ready: !isProcessingLayout,
                                   citations: citations,
                                   onDismiss: {
                                       // A presentation that waited for the sheet to go (one sheet at a time).
                                       if let next = afterChat { afterChat = nil; next() }
                                   },
                                   onOpenSettings: openSummariesSettings,
                                   ensureChat: { ensureChat(recording, state) },
                                   newChat: { ensureChat(recording, state, replacing: true) }))
        // D18: an empty chat picks its model again when the list changes or a model's availability does.
        .onChange(of: env.ranking?.listStamp) { repickIfEmpty(recording, state) }
        .onChange(of: env.ranking?.marksRevision) { repickIfEmpty(recording, state) }
        .onChange(of: env.providers?.availabilityRevision) { repickIfEmpty(recording, state) }
        // A launch route asked for this transcript's chat (`chat:<ref>`, iPhone): it opens once the transcript is
        // ready (now, or when its processing ends).
        .onChange(of: router.chatRequest, initial: true) { _, _ in
            takeChatRequest(recording, state, ready: !isProcessingLayout)
        }
        // Processed again (Try again on a failed recording): the chat read the transcript as it was, so it goes, and
        // the panel closes (the chat shows on the ready layout only). Back to ready, a new chat is made when the
        // panel opens again. Read from the stage, not the layout: the completing hold starts one update after the
        // recording turns ready, and the layout's brief "ready" between them must not drop a chat just opened.
        .onChange(of: state.phase == .processing || state.phase == .capturing) { _, processing in
            if processing { dropChat() }
        }
        .onChange(of: isProcessingLayout) { _, processing in
            // A sheet opened in that brief "ready" waits out the hold (it shows on the ready layout only).
            if !processing { takeChatRequest(recording, state, ready: true) }
        }
        #if os(macOS)
        // View → Show Chat / Hide Chat (⌘J) is enabled exactly when the toolbar's Chat shows, without the menu bar
        // decoding the transcript again.
        .focusedSceneValue(\.transcriptOffersChat, offersChat(state, processing: isProcessingLayout))
        #endif
        // Any sheet from elsewhere (Name Speaker's next voice, a gone recording's prune) closes the chat first.
        .onChange(of: router.sheet) { _, sheet in
            if sheet != nil, showsChat { showsChat = false }
        }
        .transcriptExporter(isPresented: $isExporting, export: exportItem) { errorMessage = $0 }
        .onAppear {
            loadAudio(recording)
            markSeenIfNeeded(recording)
            // Opening a transcript puts its audio first in line (on the automatic network rules), and its summary.
            env.sync?.audio?.transcriptOpened(recordingID)
            env.summaries?.transcriptOpened(recordingID)
        }
        .onChange(of: audio.canPlay) { _, canPlay in
            // The download landed while this screen is open. Never cut off another recording that is playing: the
            // player bar loads this file itself when the user presses play.
            if canPlay, !env.player.isPlaying { loadAudio(recording) }
        }
        .onDisappear {
            if env.player.loadedURL == audioURL(recording) { env.player.pause() }
        }
        .onChange(of: recording.stage) { old, new in
            if old.isProcessing, new == .ready {
                completing = true
                Task {
                    try? await Task.sleep(for: env.config.completingHold.map { .seconds($0) } ?? .milliseconds(800))
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { completing = false }
                }
            }
            if new == .ready { markSeenIfNeeded(recording) }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: flashCount)
        #endif
    }

    /// "Wed 18 Nov · 2:29 pm · 12:48"; with neither a typed nor an automatic title (the heading is the date already):
    /// "12:48". The same rule as the heading's (`TranscriptHeading`), so the date never shows twice.
    private func subtitle(_ recording: Recording) -> String {
        TranscriptHeading.subtitle(typedTitle: recording.title, autoTitle: recording.autoTitle,
                                   dateTitle: DisplayFormat.cardDate(recording.createdAt),
                                   length: DisplayFormat.duration(recording.duration))
    }

    // MARK: Processing (§6.3, redesign §2.3.4)

    private func processingShell(_ recording: Recording, _ state: TranscriptViewState,
                                 audio: RecordingAudioState) -> some View {
        let showsPanel = recording.stage.isProcessing || completing
        let canPlay = audio.canPlay && !env.recorder.isActive
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    // The title block is in the content (the bar no longer shows it); the Mac pins it above.
                    #if os(iOS)
                    headline(recording)
                    tagsLine(recording)
                    #endif
                    HStack {
                        StatusPill("Speakers pending")
                            .accessibilityIdentifier(AX.Transcript.speakersPendingPill)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.bottom, 20)
                if state.turns.isEmpty {
                    // Waiting for setup can take a while (and longer if the app was left): never "in a moment" then.
                    Text(waitsForSetup(recording)
                         ? ProcessingViewState.modelsPlaceholder : "Your transcript appears here in a moment.")
                        .font(DS.Typo.subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.Transcript.pendingPlaceholder)
                } else {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        ForEach(Array(state.turns.enumerated()), id: \.element.id) { i, turn in
                            PendingParagraph(timestamp: state.timestamp(i),
                                             text: state.displayText(i, removeFillers: env.settings.removeFillers),
                                             canPlay: canPlay,
                                             onPlay: { togglePendingPlayback(recording, from: turn.range.start) })
                        }
                    }
                }
            }
            .readingColumn()
            .padding(.top, 8)
            .padding(.bottom, showsPanel && !panelCollapsed ? panelHeight + 16 : 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Transcript.screen)
        .overlay(alignment: .bottom) {
            if showsPanel && !panelCollapsed {
                // Capped below the navigation bar; the panel scrolls its content when it is taller.
                GeometryReader { geo in
                    ProcessingPanel(recordingID: recordingID, maxHeight: geo.size.height - 8,
                                    onContinueInBackground: { continueInBackground() },
                                    onShowTranscriptNow: { setPanelCollapsed(true) })
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .safeAreaBar(edge: .top) {
            if showsPanel && panelCollapsed {
                CollapsedProgressPill(recordingID: recordingID)
                    .onTapGesture { setPanelCollapsed(false) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Shows processing progress")
                    .padding(.bottom, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        #if os(macOS)
        .pinnedTranscriptHeader {
            headline(recording)
            tagsLine(recording)
        }
        // The pane's own white surface shows (`MacTranscriptPaneLayout`).
        .scrollContentBackground(.hidden)
        #else
        .screenBackground()
        #endif
    }

    /// A pending paragraph plays from its start; tapping again while this file plays pauses (the processing layout
    /// has no player bar).
    private func togglePendingPlayback(_ recording: Recording, from start: TimeInterval) {
        let player = env.player
        if player.loadedURL == audioURL(recording), player.isPlaying { player.pause(); return }
        loadAudio(recording)
        player.seek(to: start)
        player.play()
        flashCount += 1
        playbackStarted?()
    }

    /// The recording waits for the speech-model setup (the live reason first, as the panel reads it).
    private func waitsForSetup(_ recording: Recording) -> Bool {
        ProcessingViewState.queueReason(snapshot: env.monitor.snapshot(for: recording.id),
                                        stored: recording.queueReason) == .modelsNotReady
    }

    /// iPhone: back to the Library. Mac: the transcript is the detail column's root (nothing to pop), so the panel
    /// folds into the progress pill and processing carries on while the user works.
    private func continueInBackground() {
        #if os(macOS)
        setPanelCollapsed(true)
        #else
        router.popToLibrary()
        #endif
    }

    private func setPanelCollapsed(_ collapsed: Bool) {
        withAnimation(reduceMotion ? nil : .snappy) { panelCollapsed = collapsed }
    }

    // MARK: Ready / failed (§6.4–§6.6, redesign §2.3)

    private func ready(_ recording: Recording, _ state: TranscriptViewState, audio: RecordingAudioState) -> some View {
        let removeFillers = env.settings.removeFillers
        let hits = isSearching ? state.searchHits(query, removeFillers: removeFillers) : []
        let current = hits.isEmpty ? nil : hits[Swift.min(hitIndex, hits.count - 1)]
        let url = audioURL(recording)
        let player = env.player
        let playsHere = player.loadedURL == url && player.isPlaying && player.playingClipID == nil
        // A turn plays only with the audio on this device and no recording running.
        let canPlay = audio.canPlay && !env.recorder.isActive
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(recording, state, hasAudio: audio.canPlay)
                if !state.turns.isEmpty {
                    let sections = recording.sections
                    TranscriptTurnList(state: state, removeFillers: removeFillers, audioURL: url, canPlay: canPlay,
                                       hits: hits, currentHit: current, playingTurn: playingTurn,
                                       flashTurn: flashTurn, actions: turnActions(recording, state, audio: audio),
                                       sections: sections, sectionActions: sectionActions(state),
                                       sectionTags: sectionTagOptions,
                                       naming: $turnNamingPopover, namingTurn: namingTurn,
                                       onPlayingTurnHeight: { scroll.playingTurnHeight = $0 })
                        .padding(.top, 18)
                }
            }
            .readingColumn()
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollPosition($position)
        // Paper under glass: text that scrolls under the floating player is obscured, not read through it.
        #if os(macOS)
        // Board Main: the capsule floats on the pane with no band or line across it; the words fade out under it.
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        #else
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        #endif
        .onScrollPhaseChange { _, phase in
            // Programmatic scrolls report `.animating` and never turn following off.
            if phase == .tracking || phase == .interacting { apply(.userScrolled, state) }
        }
        .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.05) { ids in
            scroll.visibleIDs = Set(ids)
            reportPlayingTurnVisibility(state)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in
            scroll.viewportHeight = height
        }
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.contentInsets.top < 60
        } action: { _, onScreen in
            #if os(iOS)
            // On the Mac the header never scrolls away.
            scroll.headerOnScreen = onScreen
            #endif
            // iPhone (new home): the bar shows the title once the in-content title has scrolled under it.
            if headlineHidden == onScreen { headlineHidden = !onScreen }
        }
        .background {
            PlayingTurnProbe(turns: state.turns, audioURL: url, playingTurn: $playingTurn)
        }
        .onChange(of: playingTurn) { _, turn in
            reportPlayingTurnVisibility(state)
            apply(.playingTurnChanged(turn), state)
            stepPlayFilter(turn, state)
        }
        .onChange(of: playsHere) { _, playing in apply(playing ? .playbackStarted : .playbackPaused, state) }
        .onChange(of: sectionJump, initial: true) { _, start in
            guard let start, !state.turns.isEmpty else { return }
            sectionJump = nil
            Task { @MainActor in
                await Task.yield()
                jumpToSection(start, state)
            }
        }
        .onChange(of: voiceOverEnabled, initial: true) { _, on in apply(.voiceOver(on), state) }
        .onChange(of: current) { _, hit in
            guard let hit, state.turns.indices.contains(hit.turnIndex) else { return }
            apply(.searchStepped, state)
            withAnimation(reduceMotion ? nil : .snappy) {
                position.scrollTo(id: state.turns[hit.turnIndex].id, anchor: .center)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Transcript.screen)
        .overlay(alignment: .bottom) {
            if follow.showsBackToNow {
                BackToNowButton(direction: follow.backToNowDirection) { apply(.backToNow, state) }
                    .padding(.bottom, 10)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: follow.showsBackToNow)
        .safeAreaBar(edge: .top) {
            if isSearching {
                TranscriptSearchBar(query: $query,
                                    countText: TranscriptViewState.searchCountText(
                                        current: hits.isEmpty ? nil : Swift.min(hitIndex, hits.count - 1), total: hits.count),
                                    canStep: !hits.isEmpty,
                                    onPrevious: { stepHit(-1, total: hits.count) },
                                    onNext: { stepHit(1, total: hits.count) },
                                    onClose: { closeFind() },
                                    focusRequest: searchFocusRequest,
                                    focusOnAppear: findTakesFocus)
            }
        }
        #if os(macOS)
        .pinnedTranscriptHeader { macPinnedLines(recording, state, hasAudio: audio.canPlay) }
        #endif
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 8) {
                // Play Karan's turns (new home's chip menu): what is playing, and × to play everyone again.
                if playFilterKey != nil {
                    TranscriptPlayFilterBar(name: playFilterName) { playFilterKey = nil }
                        .transition(.opacity)
                }
                let playerBar = TranscriptPlayer(
                    audioURL: url, peaks: recording.peaks, duration: recording.duration, turns: state.turns,
                    marks: recording.marks, slotForKey: { state.speaker($0)?.slot },
                    showsPlayer: !env.recorder.isActive, slot: .recording(audio, recording.id),
                    pulse: slotPulse, onScrub: { t in
                        playFilterKey = nil
                        seeked(to: t, state)
                    })
                #if os(iOS)
                // One bottom bar (glass build of 2026-12-19, board P-Transcript): the player and, beside it, "Ask",
                // which opens the chat sheet (`transcript-redesign.md` "Glass build").
                HStack(alignment: .bottom, spacing: 0) {
                    playerBar
                    if !isSearching, offersChat(state, processing: false) {
                        TranscriptAskField { openChat(recording, state) }
                            .padding(.trailing, 12)
                            .padding(.bottom, 2)
                    }
                }
                #else
                // The words fade into the pane under the floating capsule, so none shows through or below it.
                playerBar
                    .background {
                        LinearGradient(stops: [.init(color: DS.Colour.surface.opacity(0), location: 0),
                                               .init(color: DS.Colour.surface, location: 0.45)],
                                       startPoint: .top, endPoint: .bottom)
                            .padding(.top, -14)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                #endif
            }
        }
        // The search field sits at the top; keep the player at the bottom behind the keyboard.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onChange(of: query) { hitIndex = 0 }
        #if os(macOS)
        // The pane's own white surface shows (`MacTranscriptPaneLayout`).
        .scrollContentBackground(.hidden)
        #else
        .screenBackground()
        #endif
    }

    #if os(iOS)
    /// The bar: ⋯, Share and Copy (Share since the glass build of 2026-12-19), with the title in the middle once the
    /// in-content title has scrolled away. The Mac has none: the pane's top strip (`macToolbar`) holds Share, Copy, ⋯
    /// and the inspector toggle.
    @ToolbarContentBuilder
    private func toolbar(_ recording: Recording, _ state: TranscriptViewState, audio: RecordingAudioState,
                         processing: Bool) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(headlineHidden ? recording.displayTitle : "")
                .font(DS.Typo.headline)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .accessibilityHidden(!headlineHidden)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItemGroup(placement: .trailingBar) {
            moreMenu(recording, state, audio: audio, processing: processing)
            shareButton(recording, processing: processing)
            copyControl(recording, state, processing: processing)
        }
    }

    /// Share, in the bar (board P-Transcript): opens the share sheet, and names the first person the recording is
    /// shared with ("Sam"). Where sharing is not available (Sync with iCloud off) it shares the transcript's text
    /// file, as the Copy menu's Share… does.
    @ViewBuilder
    private func shareButton(_ recording: Recording, processing: Bool) -> some View {
        if !processing, recording.stage == .ready, let owner = env.sync?.sharing {
            let first = owner.index()?.badges(recordingID: recordingID).first?.name
            Button { openShareSheet(recording) } label: {
                if let first {
                    Label(first, systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon)
                } else {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            .tint(DS.Colour.ink)
            .accessibilityLabel(first.map { SharingCopy.sharedLine([$0]) } ?? "Share")
            .accessibilityIdentifier(AX.Transcript.shareButton)
        } else if let share = shareExport(recording, processing: processing) {
            ShareLink(item: share, preview: SharePreview(share.fileName)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .tint(DS.Colour.ink)
            .accessibilityIdentifier(AX.Transcript.shareButton)
        }
    }
    #endif

    // MARK: Mac pane: toolbar and inspector (glass build of 2026-12-19)

    /// The inspector's state: the root's (kept across recordings), else this view's own.
    private var inspector: Binding<TranscriptInspectorState> { inspectorBinding ?? $ownInspector }

    /// The inspector is drawn: on the Mac's ready layout while it is open, beside the transcript when the window has
    /// room, else only at its Chat tab (floating over the pane, so chat stays in reach in a narrow window). While it
    /// is not drawn, everything it would hold is in the transcript column, as before the glass build. Never on the
    /// iPhone.
    private func inspectorShown(processing: Bool) -> Bool {
        #if os(macOS)
        let value = inspector.wrappedValue
        return !processing && value.isOpen && (inspectorFits || value.tab == .chat)
        #else
        return false
        #endif
    }

    #if os(macOS)
    /// The tags line is on screen for ⌘T's popover: in the pinned header, or on the inspector's Info tab.
    private var macTagsLineOnScreen: Bool {
        guard let recording = matches.first else { return false }
        if recording.stage.isProcessing || recording.stage == .capturing || completing { return true }
        return !inspectorShown(processing: false) || inspector.wrappedValue.tab == .info
    }

    /// The transcript's groups in the pane's top strip (board Main): "Share  Copy  ⋯" in one glass group and the
    /// inspector toggle in a second. They sit in the `MacHomeMetrics.toolbarReserve` the top bar keeps free, and drop
    /// their titles when even that is too narrow. The pane header's Chat toggle is gone: Chat is the inspector's third
    /// tab (⌘J still opens it).
    private func macToolbar(_ recording: Recording, _ state: TranscriptViewState, audio: RecordingAudioState,
                            processing: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            macToolbarRow(recording, state, audio: audio, processing: processing, titles: true)
            macToolbarRow(recording, state, audio: audio, processing: processing, titles: false)
        }
        .frame(maxWidth: MacHomeMetrics.toolbarReserve - GlassMetrics.barInset, alignment: .trailing)
    }

    private func macToolbarRow(_ recording: Recording, _ state: TranscriptViewState, audio: RecordingAudioState,
                               processing: Bool, titles: Bool) -> some View {
        let share = shareExport(recording, processing: processing)
        let copy = SharingCopy(platform: .mac)
        let shown = inspectorShown(processing: processing)
        // In a window too narrow for it the inspector opens only at Chat (⌘J, ⋯); the toggle can still close it.
        let canToggle = !processing && (shown || inspectorFits)
        return HStack(spacing: 8) {
            GlassToolbarGroup {
                if !processing, !state.turns.isEmpty {
                    Menu {
                        if recording.stage == .ready, env.sync?.sharing != nil {
                            Button(copy.shareWith, systemImage: "person.2") { openShareSheet(recording) }
                                .accessibilityIdentifier(AX.Transcript.shareMenuShareWith)
                        }
                        if let share {
                            ShareLink(item: share, preview: SharePreview(share.fileName)) {
                                Label("Share…", systemImage: "square.and.arrow.up")
                            }
                            .accessibilityIdentifier(AX.Transcript.Menu.shareText)
                        }
                        Button("Export…", systemImage: "square.and.arrow.down") { startExport(recording) }
                            .accessibilityIdentifier(AX.Transcript.shareMenuExport)
                    } label: {
                        GlassToolbarLabel(titles ? "Share" : nil, systemImage: "square.and.arrow.up")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Share transcript")
                    .accessibilityLabel("Share")
                    .accessibilityIdentifier(AX.Transcript.shareMenu)
                }
                copyControl(recording, state, processing: processing, titles: titles)
                moreMenu(recording, state, audio: audio, processing: processing)
            }
            GlassToolbarGroup {
                GlassToolbarButton(systemImage: "sidebar.right", isOn: shown,
                                   help: shown ? "Hide Inspector" : "Show Inspector", id: AX.Inspector.toggle) {
                    inspector.wrappedValue.isOpen = !shown
                }
                .disabled(!canToggle)
                .accessibilityValue(shown ? "On" : "Off")
            }
        }
    }

    /// The inspector's content: Summary (the Summary section, moved from the column), Info, and Chat when chat is
    /// offered for this recording.
    private func macInspector(_ recording: Recording, _ state: TranscriptViewState, audio: RecordingAudioState,
                              citations: ChatCitationContext) -> some View {
        let tabs: [TranscriptInspectorTab] = offersChat(state, processing: false) ? [.summary, .info, .chat]
            : [.summary, .info]
        return TranscriptInspectorView(
            tab: Binding(get: { inspector.wrappedValue.tab }, set: { inspector.wrappedValue.tab = $0 }),
            tabs: tabs,
            summary: { SummarySection(recording: recording, onChat: nil, fillsTab: true) },
            info: { inspectorInfo(recording, state, audio: audio) },
            chat: {
                // Made when the tab first shows (`ChatPresentation`): at once when the person opens it, after the
                // selection has rested when it was open on arrival.
                if let chat {
                    ChatPanel(chat: chat, onOpenSettings: openSummariesSettings,
                              onNewChat: { ensureChat(recording, state, replacing: true) },
                              answerText: citations.answerText, onPlayAt: citations.playAt,
                              // Esc in an empty field closes the inspector, as it closed the panel (2026-12-18).
                              onClose: { inspector.wrappedValue.setShowsChat(false) },
                              focusRequest: chatFocusRequest, showsHeader: false)
                }
            })
    }

    /// The Info tab (board M-Transcript-Info): the people with their talk time (each chip keeps its menu), the space,
    /// the tags, the sections with Find Sections, who it is shared with, and the source and audio lines. Every control
    /// is the one the header had, moved; a section with nothing to show is left out.
    @ViewBuilder
    private func inspectorInfo(_ recording: Recording, _ state: TranscriptViewState,
                               audio: RecordingAudioState) -> some View {
        let people = TranscriptInfo.people(state.speakers, meProfileID: profiles.first(where: { $0.isMe })?.id)
        if state.phase == .ready, !people.isEmpty {
            TranscriptInfoSection("People") {
                Text(TranscriptInfo.talkTimeHeading)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colour.secondary)
                    .accessibilityHidden(true)
            } lines: {
                peopleChips(recording, state, talk: people)
            }
        }
        if recording.stage != .capturing {
            TranscriptInfoSection("Space") {
                Button { openSpaceControl(recording) } label: {
                    HStack(spacing: 4) {
                        Text(TranscriptSubtitle.spaceName(spaceID: recording.spaceID, spaces: Spaces.items(allTags))
                             ?? "No space")
                            .font(DS.Typo.callout14.weight(.medium))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DS.Colour.secondary)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(DS.Colour.ink)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Moves this recording to another space")
                .accessibilityIdentifier(AX.Inspector.space)
            }
        }
        TranscriptInfoSection("Tags") {
            tagsLine(recording)
        }
        if !state.turns.isEmpty, offersFindSections(recording, state) || !recording.sections.sections.isEmpty {
            TranscriptInfoSection("Sections") {
                sectionsMenu(recording, state)
            }
        }
        if recording.stage == .ready, let owner = env.sync?.sharing, let index = owner.index(),
           !index.badges(recordingID: recordingID).isEmpty {
            TranscriptInfoSection("Shared with") {
                Button("Change…") { openShareSheet(recording) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DS.Colour.accentText)
                    .accessibilityIdentifier(AX.Inspector.sharedChange)
            } lines: {
                TranscriptSharingLine(recordingID: recordingID) { openShareSheet(recording) }
            }
        }
        let source = sourceLine(recording)
        let audioText = env.copy.audioBanner(audio)?.text
        if source != nil || audioText != nil {
            TranscriptInfoSection("Source") {
                if let source { TranscriptInfoLine(text: source, id: AX.Inspector.source) }
                if let audioText { TranscriptInfoLine(text: audioText, id: AX.Inspector.audio) }
            }
        }
    }

    /// "Microphone and Mac audio · recorded on a Mac" (`TranscriptInfo.sourceLine`); nil for an imported file and for
    /// a recording that does not say which kind of device made it. It never says "this Mac": a recording does not
    /// say which Mac made it, only that one did.
    private func sourceLine(_ recording: Recording) -> String? {
        guard recording.source != .imported, let channel = recording.captureChannel else { return nil }
        let platform: DevicePlatform = channel == CaptureChannel.mac ? .mac
            : (channel == CaptureChannel.ipad ? .iPad : .iPhone)
        let sources: CaptureSources = CaptureDetail.decode(recording.captureDetailJSON)?.captureSources ?? .microphone
        return TranscriptInfo.sourceLine(source: sources, platform: platform, onThisDevice: false)
    }

    /// Naming from a turn's name: the popover opens at that name.
    private func nameInPopover(_ context: NameSpeakerContext) { turnNamingPopover = context }
    #endif

    /// The share file of this transcript (nil while processing).
    private func shareExport(_ recording: Recording, processing: Bool) -> TranscriptExport? {
        processing ? nil : exports.export(recording, document: cache.document(recording.transcriptData),
                                          tags: recording.tags(resolvingIn: tagsByID),
                                          hideFillers: env.settings.removeFillers)
    }

    /// ⋯ (the iPhone bar's, and the Mac toolbar group's).
    private func moreMenu(_ recording: Recording, _ state: TranscriptViewState, audio: RecordingAudioState,
                          processing: Bool) -> some View {
        TranscriptMoreMenu(
            layout: processing ? .processing : .ready,
            showsNameSpeakers: !state.speakersNeedingName.isEmpty,
            hideFillers: Binding(get: { env.settings.removeFillers }, set: { env.settings.removeFillers = $0 }),
            audioURL: audio.canPlay ? audioURL(recording) : nil,
            shareTitle: recording.displayTitle,
            onFind: { openFind() },
            onRename: { isEditingTitle = true },
            onTags: { afterClosingChat { showsTagSheet = true } },
            onNameSpeakers: { nameSpeakers(state) },
            summaryRecording: processing ? nil : recording,
            // Chat about this recording: the ready layout with turns (none for no speech). It opens the panel
            // even when chat can't run here, which then says why.
            onChat: offersChat(state, processing: processing) ? { openChat(recording, state) } : nil,
            canDelete: recording.stage != .capturing,
            onDelete: { afterClosingChat { isConfirmingDelete = true } },
            glass: Self.glassToolbar,
            onFindSections: !processing && !state.turns.isEmpty && offersFindSections(recording, state)
                ? { findSections() } : nil,
            findingSections: env.summaries?.findingSections == recordingID)
        .tint(DS.Colour.ink)
    }

    /// Copy (shown whenever there is text: ready or failed with turns, also while a recording runs elsewhere, and the
    /// processing layout once paragraphs exist).
    @ViewBuilder
    private func copyControl(_ recording: Recording, _ state: TranscriptViewState, processing: Bool,
                             titles: Bool = true) -> some View {
        if !state.turns.isEmpty {
            CopyControl(layout: processing ? .processing : .ready, didCopy: didCopy,
                        onCopy: { style in
                            TranscriptCommands.copy(recording, style: style, hideFillers: env.settings.removeFillers)
                        },
                        share: Self.sharesInCopyMenu ? shareExport(recording, processing: processing) : nil,
                        onExport: processing ? nil : { afterClosingChat { startExport(recording) } },
                        onCopySummary: processing || readySummary(recording) == nil ? nil : {
                            copySummary(recording)
                        },
                        // iPhone: Share with… is in the Copy menu (the Mac has its own toolbar item).
                        onShareWith: Self.sharesInCopyMenu && !processing && recording.stage == .ready
                            && env.sync?.sharing != nil ? { openShareSheet(recording) } : nil,
                        glass: Self.glassToolbar, showsTitle: titles)
                .tint(DS.Colour.ink)
        }
    }

    /// iPhone: Share… is in the Copy menu. Mac: it is a toolbar item of its own, and the Copy menu offers Export….
    #if os(macOS)
    private static let sharesInCopyMenu = false
    /// Copy and ⋯ are drawn for the Mac's glass toolbar group; the iPhone's are the navigation bar's own.
    private static let glassToolbar = true
    #else
    private static let sharesInCopyMenu = true
    private static let glassToolbar = false
    #endif

    // MARK: Header (redesign §2.3.2)

    /// The header of 2026-12-16 (`transcript-redesign.md` "Header", tranche 2.6): the title and
    /// "Yesterday · 4:10 pm · 42 min · Work" (the space opens the space control), the people chips with their menus,
    /// the tags line, then the ask row, "Shared with", the summary, the failed and no-speech cards. The classic header
    /// (the speakers line) went with the old roots at the swap (2026-12-16).
    ///
    /// On the Mac the title, people and tags (`pinnedLines`) stay above the scrolling part; the rest scrolls
    /// (2026-12-18, Liam: "keep the heading and meta data frozen (not the summary)").
    ///
    /// Glass build of 2026-12-19: on the Mac the ask row is pinned too, and while the inspector shows, "Shared with"
    /// and the summary are in it, not here.
    @ViewBuilder
    private func header(_ recording: Recording, _ state: TranscriptViewState, hasAudio: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            #if os(iOS)
            pinnedLines(recording, state)
            #endif
            headerTail(recording, state, hasAudio: hasAudio)
        }
    }

    #if os(iOS)
    /// The iPhone's title block (board P-Transcript): the title and meta line, the people and the tags on one line
    /// while they fit in it (the tags under the people otherwise), the naming coach and the recognised line under
    /// them, then Sections.
    @ViewBuilder
    private func pinnedLines(_ recording: Recording, _ state: TranscriptViewState) -> some View {
        headline(recording)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 6) {
                peopleChips(recording, state)
                tagsLine(recording)
            }
            VStack(alignment: .leading, spacing: 12) {
                peopleChips(recording, state)
                tagsLine(recording)
            }
        }
        namingLines(state)
        sectionsMenu(recording, state)
    }
    #else
    /// The Mac's pinned header (glass build of 2026-12-19): the title and meta line, the ask row, the naming coach
    /// and the recognised line. While the inspector shows, the people, tags and sections are on its Info tab; while it
    /// does not, they are here, as before (2026-12-18, Liam: "keep the heading and meta data frozen").
    @ViewBuilder
    private func macPinnedLines(_ recording: Recording, _ state: TranscriptViewState, hasAudio: Bool) -> some View {
        headline(recording)
        if !inspectorShown(processing: false) {
            peopleChips(recording, state)
            // Find Sections and the jump list are with the tags (2026-12-18, Liam), so they stay in reach while reading.
            HStack(alignment: .center, spacing: 12) {
                tagsLine(recording)
                sectionsMenu(recording, state)
                Spacer(minLength: 0)
            }
        }
        askRow(recording, state, hasAudio: hasAudio)
        namingLines(state)
    }
    #endif

    /// The people chips with their menus (`TranscriptChips`); with `talk`, one to a row over a talk-time bar (the
    /// Mac inspector's Info tab). W6's naming popover hangs on them (the iPhone names in a sheet).
    @ViewBuilder
    private func peopleChips(_ recording: Recording, _ state: TranscriptViewState,
                             talk: [TranscriptInfo.Person]? = nil) -> some View {
        let chips = TranscriptChips.chips(speakers: state.speakers, turnKeys: state.turns.map(\.effectiveSpeakerKey))
        if state.phase == .ready, !chips.isEmpty {
            TranscriptPeopleChips(chips: chips, talk: talk) { chip, action in
                chipAction(chip, action, recording: recording, state: state)
            }
            .equatable()
            .namingPopover($namingPopover)
        }
    }

    /// W6's naming coach card and "Recognised Karan" line, under the people (ready layout only).
    @ViewBuilder
    private func namingLines(_ state: TranscriptViewState) -> some View {
        if state.phase == .ready {
            NamingCoachCard(recordingID: recordingID, speakers: state.speakers)
            RecognisedLine(speakers: state.speakers)
        }
    }

    /// Find Sections is offered for this recording (`tag-sections.md`): models here, and 10 minutes or more.
    private func offersFindSections(_ recording: Recording, _ state: TranscriptViewState) -> Bool {
        env.summaries != nil && recording.duration >= RecordingSections.minAIRecordingSeconds
    }

    @ViewBuilder
    private func sectionsMenu(_ recording: Recording, _ state: TranscriptViewState) -> some View {
        let sections = recording.sections
        let finds = offersFindSections(recording, state)
        if !state.turns.isEmpty, finds || !sections.sections.isEmpty {
            SectionsJumpMenu(sections: sections, jump: { jumpToSection($0.start, state) },
                             findSections: finds ? { findSections() } : nil,
                             finding: env.summaries?.findingSections == recordingID)
        }
    }

    /// The title block, with the space control (a popover from it on the Mac; a sheet on the iPhone, from
    /// `content`).
    private func headline(_ recording: Recording) -> some View {
        let spaces = Spaces.items(allTags)
        // Only the Mac names the source ("· Microphone ·"); the iPhone records the microphone alone
        // (`transcript-redesign.md` "Header").
        #if os(macOS)
        let form = TranscriptSubtitle.Form.mac
        let detail = CaptureDetail.decode(recording.captureDetailJSON)
        let source = TranscriptSubtitle.sourceName(recordingSource: recording.source,
                                                   captureSources: detail?.captureSources ?? .microphone)
        #else
        let form = TranscriptSubtitle.Form.phone
        let source: String? = nil
        #endif
        let subtitle = TranscriptSubtitle.make(
            createdAt: recording.createdAt, duration: recording.duration,
            showsDate: recording.title != nil || recording.autoTitle != nil,
            source: source,
            spaceName: TranscriptSubtitle.spaceName(spaceID: recording.spaceID, spaces: spaces),
            form: form, now: env.clock.now)
        return TranscriptHeadline(title: recording.title, autoTitle: recording.autoTitle,
                                  dateTitle: DisplayFormat.cardDate(recording.createdAt), subtitle: subtitle,
                                  isEditing: $isEditingTitle,
                                  onCommit: { title in perform { try env.store.rename(id: recordingID, title: title) } },
                                  onSpace: recording.stage == .capturing ? nil : { openSpaceControl(recording) })
        #if os(macOS)
            .popover(isPresented: $showsSpaceSheet, arrowEdge: .bottom) {
                spaceSheet(recording)
            }
        #endif
    }

    /// The space control's content: the reason line, the spaces, "No space".
    private func spaceSheet(_ recording: Recording) -> some View {
        let spaces = Spaces.items(allTags)
        return TranscriptSpaceSheet(recordingID: recordingID, current: recording.spaceID,
                                    setByHand: recording.isSpaceSetByHand, spaces: spaces,
                                    explanation: spaceExplanation) { option in
            guard TranscriptSpaceControl.writes(option, current: recording.spaceID, spaces: spaces,
                                                setByHand: recording.isSpaceSetByHand) else { return }
            perform { try env.store.setSpace(option.spaceID, for: recordingID, byHand: true) }
        }
    }

    /// Works out the reason line (the store's filing rules where it can; else what the recording holds), then shows
    /// the space control.
    private func openSpaceControl(_ recording: Recording) {
        let spaces = Spaces.items(allTags)
        let fallback = TranscriptSpaceControl.fallbackExplanation(current: recording.spaceID,
                                                                  setByHand: recording.isSpaceSetByHand, spaces: spaces)
        if let store = env.store as? LibraryStore, let explained = try? store.spaceExplanation(recordingID: recordingID) {
            spaceExplanation = explained
        } else {
            spaceExplanation = fallback
        }
        afterClosingChat { showsSpaceSheet = true }
    }

    /// A people chip's choice (`TranscriptChips.menu`).
    private func chipAction(_ chip: TranscriptChip, _ action: TranscriptChip.Action, recording: Recording,
                            state: TranscriptViewState) {
        let key = chip.key
        switch action {
        case .name:
            let rest = state.speakersNeedingName.map(\.key).filter { $0 != key }
            let context = NameSpeakerContext(recordingID: recordingID, key: key, mode: .name, followUps: rest)
            #if os(macOS)
            // The Mac names in W6's popover on the chip (glass build); Rename… and This isn't Karan keep the sheet.
            namingPopover = context
            #else
            afterClosingChat { router.nameSpeaker(context) }
            #endif
        case .rename:
            afterClosingChat { router.nameSpeaker(NameSpeakerContext(recordingID: recordingID, key: key, mode: .name)) }
        case .notThisPerson:
            afterClosingChat {
                router.nameSpeaker(NameSpeakerContext(recordingID: recordingID, key: key, mode: .correct(turnID: nil)))
            }
        case .playTurns:
            playSpeaker(key, name: chip.name, recording: recording, state: state)
        case .open(let profileID):
            afterClosingChat { router.path.append(.person(profileID)) }
        case .discard:
            discarding = chip
        }
    }

    /// Discard Voice…, confirmed: the voice stays in the transcript, learns nothing and is never asked about again.
    private func discard(_ chip: TranscriptChip) {
        perform { _ = try env.store.discardSpeaker(recordingID: recordingID, key: chip.key) }
        showToast(TranscriptChips.discardedToast(chip.name), announce: true)
    }

    /// Play Karan's turns: plays from their first turn and skips everyone else's until × , a turn tapped, a seek, or
    /// their last turn ends (`TranscriptSpeakerPlayback`).
    private func playSpeaker(_ key: SpeakerKey, name: String, recording: Recording, state: TranscriptViewState) {
        let audio = env.audioState(recording)
        guard !env.recorder.isActive else { return }
        guard audio.canPlay else {
            slotPulse += 1
            if let text = env.copy.audioBanner(audio)?.text { AccessibilityNotification.Announcement(text).post() }
            return
        }
        guard let start = TranscriptSpeakerPlayback.start(for: key, in: state.turns) else { return }
        let player = env.player
        loadAudio(recording)
        player.seek(to: start)
        seeked(to: start, state)
        playFilterKey = key
        playFilterName = name
        player.play()
        playbackStarted?()
    }

    /// While Play Karan's turns runs, each turn the playhead enters: keep playing, skip ahead to their next turn, or
    /// stop after their last.
    private func stepPlayFilter(_ turn: Int?, _ state: TranscriptViewState) {
        guard let key = playFilterKey, env.player.isPlaying else { return }
        switch TranscriptSpeakerPlayback.step(enteringTurn: turn, at: env.player.currentTime, key: key, turns: state.turns) {
        case .keepPlaying:
            break
        case .seek(let time):
            env.player.seek(to: time)
            seeked(to: time, state)
        case .stop:
            env.player.pause()
            playFilterKey = nil
        }
    }

    /// The header's tail: the ask row, "Shared with", the summary and the cards.
    @ViewBuilder
    private func headerTail(_ recording: Recording, _ state: TranscriptViewState, hasAudio: Bool) -> some View {
        #if os(iOS)
        // The Mac pins the ask row with the title (`macPinnedLines`).
        askRow(recording, state, hasAudio: hasAudio)
        #endif
        // On the Mac, while the inspector shows, these two are in it (Info and Summary).
        if !inspectorShown(processing: false) {
            // Shared with someone: "Shared with Sam · Sending…"; a tap opens the share sheet.
            if recording.stage == .ready {
                TranscriptSharingLine(recordingID: recordingID) { openShareSheet(recording) }
            }
            // The Summary section (ready layout only; the processing layout and its completing hold have none).
            SummarySection(recording: recording, onChat: sectionChat(recording, state))
        }
        switch state.banner {
        case .failed(let message):
            FailedCard(message: message) {
                Task { await env.coordinator.retry(recordingID) }
            }
            .padding(.top, 6)
        case .noSpeech:
            NoSpeechCard(canPlay: hasAudio)
                .padding(.top, 6)
        default:
            EmptyView()
        }
    }

    /// "▶ Speaker 2 sounds like Karan. Yes No ×" (at most one).
    @ViewBuilder
    private func askRow(_ recording: Recording, _ state: TranscriptViewState, hasAudio: Bool) -> some View {
        if let speaker = state.askingSpeaker(isDismissed: {
            env.askDismissals.isDismissed(recordingID: recordingID, speaker: $0)
        }) {
            AskRow(speaker: speaker, detail: askDetail(speaker, recording: recording), canPlay: hasAudio,
                   isPlaying: env.player.playingClipID == askClipID(speaker.key),
                   onPlay: { playAskClip(speaker, recording: recording, state: state) },
                   onYes: { perform { _ = try env.store.confirmSuggestion(recordingID: recordingID, key: speaker.key) } },
                   onNo: {
                       perform {
                           try env.store.rejectSuggestion(recordingID: recordingID, key: speaker.key)
                           let key = speaker.key
                           afterClosingChat {
                               router.nameSpeaker(NameSpeakerContext(recordingID: recordingID, key: key))
                           }
                       }
                   },
                   onDismiss: {
                       withAnimation(reduceMotion ? nil : .snappy) {
                           env.askDismissals.dismiss(recordingID: recordingID, speaker: speaker.key)
                       }
                   })
                .transition(.opacity)
        }
    }

    private func tagsLine(_ recording: Recording) -> some View {
        TranscriptTagsLine(tags: recording.tags(resolvingIn: tagsByID),
                           onAddTag: {
                               #if os(macOS)
                               showsTagPopover = true
                               #else
                               afterClosingChat { showsTagSheet = true }
                               #endif
                           },
                           onShowTag: { router.showLibrary(tag: $0) },
                           onRemoveTag: { id in
                               // Asked first when it takes a copy from someone (`sharing-ui.md`).
                               switch UntagQuestion.make(env: env, tagID: id, recording: recording) {
                               case .ask(let question):
                                   // From the chip's context menu: asked once the menu has gone.
                                   UntagQuestion.ask(question) { untagging = $0 }
                               case .refuse:
                                   // Who would lose a copy cannot be read: the tag stays.
                                   errorMessage = SharingCopy.couldntChangeLevel
                               case .remove:
                                   perform { try env.store.removeTag(id, fromRecording: recordingID) }
                               }
                           },
                           addTagPopover: $showsTagPopover,
                           recordingID: recordingID)
    }

    /// A speaker chip (or a turn's name): a saved voice opens its profile; an unnamed or suggested voice opens naming,
    /// with the other voices still to name after it.
    private func speakerTapped(_ speaker: TranscriptSpeaker, state: TranscriptViewState) {
        afterClosingChat { showSpeaker(speaker, state: state) }
    }

    private func showSpeaker(_ speaker: TranscriptSpeaker, state: TranscriptViewState) {
        switch speaker.chipStyle {
        case .unnamed, .suggested:
            let rest = state.speakersNeedingName.map(\.key).filter { $0 != speaker.key }
            let context = NameSpeakerContext(recordingID: recordingID, key: speaker.key, mode: .name, followUps: rest)
            #if os(macOS)
            nameInPopover(context)
            #else
            router.nameSpeaker(context)
            #endif
        case .filled:
            if let profileID = speaker.profileID {
                router.path.append(.person(profileID))
            } else {
                router.nameSpeaker(NameSpeakerContext(recordingID: recordingID, key: speaker.key,
                                                      mode: .correct(turnID: nil)))
            }
        }
    }

    /// ⋯ Name speakers…: the walk through every voice that has no name yet, in ordinal order.
    private func nameSpeakers(_ state: TranscriptViewState) {
        let needing = state.speakersNeedingName
        guard let first = needing.first else { return }
        afterClosingChat {
            router.nameSpeaker(NameSpeakerContext(recordingID: recordingID, key: first.key, mode: .name,
                                                  followUps: needing.dropFirst().map(\.key)))
        }
    }

    private func askClipID(_ key: SpeakerKey) -> String { "ask-\(recordingID.uuidString)-\(key)" }

    /// Why it asks when Karan was learned on another device (§7), else nil (the line then says "Speaker 2 sounds like
    /// Karan.").
    private func askDetail(_ speaker: TranscriptSpeaker, recording: Recording) -> String? {
        let suggested = speaker.suggestedProfileID.flatMap { id in profiles.first { $0.id == id } }
        return NameSpeakerModel.askPrompt(suggested: suggested, recordingChannel: recording.captureChannel, copy: env.copy)
    }

    private func playAskClip(_ speaker: TranscriptSpeaker, recording: Recording, state: TranscriptViewState) {
        let id = askClipID(speaker.key)
        if env.player.playingClipID == id { env.player.pause(); return }
        let clip = CleanSpeech.listenClips(for: speaker.key, turns: state.turns, max: 1).first?.range
            ?? state.turns.first { $0.effectiveSpeakerKey == speaker.key }.map {
                TimeRange(start: $0.range.start, end: Swift.min($0.range.end, $0.range.start + AlignmentConfig.default.listenClipMax))
            }
        guard let clip else { return }
        env.player.playClip(url: audioURL(recording), range: clip, id: id)
    }

    // MARK: Turn actions (redesign §4.9)

    private func turnActions(_ recording: Recording, _ state: TranscriptViewState, audio: RecordingAudioState) -> TurnActions {
        TurnActions(
            chip: { i in
                guard let speaker = state.speaker(forTurn: i) else { return }
                namingTurn = state.turns.indices.contains(i) ? state.turns[i].id : nil
                speakerTapped(speaker, state: state)
            },
            play: { i in playFrom(i, recording: recording, state: state, audio: audio) },
            changeSpeaker: { i in
                guard state.turns.indices.contains(i), let key = state.turns[i].effectiveSpeakerKey else { return }
                let turnID = state.turns[i].id
                afterClosingChat {
                    router.nameSpeaker(NameSpeakerContext(recordingID: recordingID, key: key, mode: .correct(turnID: turnID)))
                }
            },
            copyTurn: { i in
                guard state.turns.indices.contains(i) else { return }
                Pasteboard.copy(RecordingText.copyTurn(recording, turn: state.turns[i],
                                                       hideFillers: env.settings.removeFillers))
                showToast("Copied", announce: true)
            },
            copyText: { i in
                Pasteboard.copy(state.displayText(i, removeFillers: env.settings.removeFillers))
                showToast("Copied", announce: true)
            },
            startSection: { i in
                guard state.turns.indices.contains(i) else { return }
                let start = (state.turns[i].range.start * 10).rounded(.down) / 10
                do {
                    let id = try env.store.addSection(recordingID: recordingID, start: start, title: "")
                    renamingSection = SectionRename(id: id, text: "")
                } catch {
                    errorMessage = SectionCopy.failed
                }
            })
    }

    // MARK: Sections (V13, `tag-sections.md`)

    /// Ordinary tags for a section's Tags menu, in display order.
    private var sectionTagOptions: [TagOption] {
        allTags.filter { !$0.isSpace }.map { TagOption($0, count: 0, isApplied: false) }.sorted(by: TagOption.displayOrder)
    }

    private func sectionActions(_ state: TranscriptViewState) -> SectionActions {
        SectionActions(
            tags: sectionTagOptions,
            rename: { s in renamingSection = SectionRename(id: s.id, text: s.title) },
            toggleTag: { s, tag in
                var ids = s.tagIDs
                if let i = ids.firstIndex(of: tag) { ids.remove(at: i) } else { ids.append(tag) }
                guard ids.count <= RecordingSections.maxTags else { showToast(SectionCopy.tagLimit, announce: true); return }
                do { try env.store.updateSection(recordingID: recordingID, sectionID: s.id, title: nil, tagIDs: ids) } catch {
                    errorMessage = SectionCopy.failed
                }
            },
            remove: { s in
                do { try env.store.removeSection(recordingID: recordingID, sectionID: s.id) } catch {
                    errorMessage = SectionCopy.failed
                }
            },
            jump: { s in jumpToSection(s.start, state) })
    }

    private func jumpToSection(_ start: Double, _ state: TranscriptViewState) {
        guard let i = SpeakerTimeline.turnIndex(at: start + TranscriptSections.tolerance, in: state.turns) else { return }
        scrollToTurn(i, state)
    }

    private func commitSectionRename() {
        guard let r = renamingSection else { return }
        renamingSection = nil
        do { try env.store.updateSection(recordingID: recordingID, sectionID: r.id, title: r.text, tagIDs: nil) } catch {
            errorMessage = SectionCopy.failed
        }
    }

    /// Find Sections: the AI splits the transcript (`SummaryJobs.findSectionsNow`).
    private func findSections() {
        guard let jobs = env.summaries else { return }
        let id = recordingID
        Task { @MainActor in
            let outcome = await jobs.findSectionsNow(id)
            if let text = SectionCopy.outcome(outcome) { showToast(text, announce: true) }
        }
    }

    /// Tap a turn: play from its start, or pause when it is the turn playing now. Without the audio here the bottom
    /// slot pulses and VoiceOver reads where the audio is; while a recording runs nothing happens.
    private func playFrom(_ i: Int, recording: Recording, state: TranscriptViewState, audio: RecordingAudioState) {
        guard state.turns.indices.contains(i), !env.recorder.isActive else { return }
        guard audio.canPlay else {
            slotPulse += 1
            if let text = env.copy.audioBanner(audio)?.text { AccessibilityNotification.Announcement(text).post() }
            return
        }
        let player = env.player
        flash(i)
        playFilterKey = nil
        if playingTurn == i, player.loadedURL == audioURL(recording), player.isPlaying, player.playingClipID == nil {
            player.pause()
            return
        }
        loadAudio(recording)
        player.seek(to: state.turns[i].range.start)
        // The tapped turn is on screen: following picks up from it without scrolling.
        apply(.tappedTurn(i), state)
        apply(.playingTurnVisibility(visible: true, isBelow: false), state)
        player.play()
        playbackStarted?()
    }

    /// A time in a chat answer (O2): what `playFrom` does, from that time. While a recording runs nothing happens;
    /// without the audio here the bottom slot pulses and VoiceOver reads where the audio is (the panel shows no links
    /// then, so this is only a link drawn just before the audio went); `ChatCitations.choice` decides which. A time at
    /// the very end plays the last second (`ChatCitations.playStart`). The turn at that time comes on screen, and on the
    /// iPhone the chat sheet goes to its medium height so the transcript shows above it.
    private func playAt(_ time: TimeInterval, recording: Recording, state: TranscriptViewState,
                        audio: RecordingAudioState) {
        switch ChatCitations.choice(canPlay: audio.canPlay, recorderActive: env.recorder.isActive) {
        case .ignore:
            return
        case .cannotPlay:
            slotPulse += 1
            if let text = env.copy.audioBanner(audio)?.text { AccessibilityNotification.Announcement(text).post() }
            return
        case .play:
            break
        }
        playFilterKey = nil
        let player = env.player
        loadAudio(recording)
        // A time at the very end starts a second before it: the player would take the end itself as finished and
        // play from 0:00. The file's own length counts when it is the shorter.
        let end = player.duration > 0 ? Swift.min(recording.duration, player.duration) : recording.duration
        let start = ChatCitations.playStart(time, duration: end)
        player.seek(to: start)
        seeked(to: start, state)
        player.play()
        playbackStarted?()
        #if os(iOS)
        if showsChat, chatDetent != .medium { chatDetent = .medium }
        #endif
    }

    /// The 0.25 s pressed flash behind a tapped turn, with the selection haptic (iPhone).
    private func flash(_ i: Int) {
        flashTurn = i
        flashCount += 1
        let count = flashCount
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard flashCount == count else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { flashTurn = nil }
        }
    }

    // MARK: Follow playback (redesign §4.12)

    /// Feeds `FollowPlayback` and scrolls to the turn it returns.
    private func apply(_ event: FollowPlayback.Event, _ state: TranscriptViewState) {
        var next = follow
        let target = next.handle(event)
        if next != follow { follow = next }
        if let target { scrollToTurn(target, state) }
    }

    /// A seek from the player: the turn at the new position is the playing turn at once (the probe would only catch
    /// up on a later render), and following brings it on screen, playing or paused.
    private func seeked(to time: TimeInterval, _ state: TranscriptViewState) {
        let turn = SpeakerTimeline.turnIndex(at: time, in: state.turns)
        apply(.scrubbed(to: turn), state)
        if playingTurn != turn { playingTurn = turn }
    }

    /// Whether the playing turn is on screen, and which way it is when not (from the scroll view's visible targets).
    private func reportPlayingTurnVisibility(_ state: TranscriptViewState) {
        guard let turn = playingTurn, state.turns.indices.contains(turn) else { return }
        let visible = scroll.visibleIDs.contains(state.turns[turn].id)
        var isBelow = true
        if !visible, !scroll.visibleIDs.isEmpty {
            let shown = state.turns.indices.filter { scroll.visibleIDs.contains(state.turns[$0].id) }
            if let last = shown.last { isBelow = turn > last }
        }
        apply(.playingTurnVisibility(visible: visible, isBelow: isBelow), state)
    }

    /// Brings turn `i` to 30% from the top (a turn taller than 70% of the screen to its top). A long transcript's
    /// lazy layout can land off target, so once the scroll has settled it checks once more and corrects without
    /// animation.
    private func scrollToTurn(_ i: Int, _ state: TranscriptViewState) {
        guard state.turns.indices.contains(i) else { return }
        let id = state.turns[i].id
        let tall = scroll.viewportHeight > 0 && scroll.playingTurnHeight > scroll.viewportHeight * 0.7
        let anchor: UnitPoint = tall ? .top : UnitPoint(x: 0.5, y: 0.3)
        scroll.generation += 1
        let generation = scroll.generation
        let correct = {
            Task {
                try? await Task.sleep(for: .milliseconds(120))
                guard scroll.generation == generation, !scroll.visibleIDs.contains(id) else { return }
                position.scrollTo(id: id, anchor: anchor)
            }
        }
        if reduceMotion {
            position.scrollTo(id: id, anchor: anchor)
            _ = correct()
        } else {
            withAnimation(.smooth(duration: 0.35)) {
                position.scrollTo(id: id, anchor: anchor)
            } completion: {
                _ = correct()
            }
        }
    }

    // MARK: Find

    private func openFind() {
        findTakesFocus = true
        withAnimation(reduceMotion ? nil : .snappy) { isSearching = true }
        searchFocusRequest += 1
    }

    /// Find already holding `text` (a search result opened with a keyword on): the bar shows the first match and its
    /// count; the field does not take the focus, so the keyboard stays down and the transcript can be read.
    private func openFind(text: String) {
        findTakesFocus = false
        withAnimation(reduceMotion ? nil : .snappy) {
            isSearching = true
            query = text
        }
    }

    private func closeFind() {
        withAnimation(reduceMotion ? nil : .snappy) {
            isSearching = false
            query = ""
        }
    }

    private func stepHit(_ delta: Int, total: Int) {
        guard total > 0 else { return }
        hitIndex = (hitIndex + delta + total) % total
    }

    // MARK: Copy, export, rename, delete

    /// The Copy glyph morphs to a checkmark for 1.5 s and the toast says how it was copied (VoiceOver heard the same
    /// words from `TranscriptCommands.copy`).
    private func showCopied(_ style: TranscriptCopy.Style) {
        let hasSpeakers = matches.first.flatMap { cache.document($0.transcriptData) }?
            .turns.contains { $0.effectiveSpeakerKey != nil } ?? true
        showToast(TranscriptCommands.copiedText(style, hasSpeakers: hasSpeakers))
        withAnimation(reduceMotion ? nil : .snappy) { didCopy = true }
        copyGeneration += 1
        let generation = copyGeneration
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard copyGeneration == generation else { return }
            withAnimation(reduceMotion ? nil : .snappy) { didCopy = false }
        }
    }

    // MARK: Chat

    /// Chat is offered (the Mac toolbar's Chat, ⋯ Chat about this recording, View → Show Chat): the ready layout
    /// (ready, or failed with turns) with turns, where this app has model providers. The panel says why when chat
    /// can't run.
    private func offersChat(_ state: TranscriptViewState, processing: Bool) -> Bool {
        !processing && !state.turns.isEmpty && env.providers != nil
    }

    /// Opens the chat `chat:<ref>` asked for, once this transcript is ready; the request is used then.
    private func takeChatRequest(_ recording: Recording, _ state: TranscriptViewState, ready: Bool) {
        guard router.chatRequest == recordingID, ready else { return }
        router.chatRequest = nil
        openChat(recording, state)
    }

    /// Ends the chat and closes its panel (the Mac's inspector closes by itself on the processing layout, and stays
    /// open across recordings, so its flag is left alone).
    private func dropChat() {
        chat?.stop()
        chat = nil
        showsChat = false
    }

    /// Makes the chat when its panel first shows, pinned to the first model in the list that is ready on this device
    /// (`ModelRanking.chatPick`, D18), else Apple's model, whose unavailable line the panel then shows. `replacing`:
    /// New Chat, or an empty chat picking again; the old chat is stopped and a new one, with a new pick and a new mode
    /// and budget, takes its place. Only stored values are read here, and the turns decoded already tell whether there
    /// is text: the chat builds its lines and index off the main actor when it prepares (F1).
    private func ensureChat(_ recording: Recording, _ state: TranscriptViewState, replacing: Bool = false) {
        guard chat == nil || replacing, let providers = env.providers else { return }
        chat?.stop()
        if let ranking = env.ranking {
            chat = TranscriptChat(recording: recording, turns: state.turns, ranking: ranking, jobs: env.summaries)
        } else {
            chat = TranscriptChat(recording: recording, turns: state.turns, provider: providers.onDevice,
                                  jobs: env.summaries)
        }
    }

    /// D18: while nothing has been asked, the chat picks its model again when its row is removed, or stops being ready
    /// while another row is (`TranscriptChat.wantsNewPick`). Called when the list or a provider's availability changes.
    private func repickIfEmpty(_ recording: Recording, _ state: TranscriptViewState) {
        guard let chat, chat.wantsNewPick else { return }
        ensureChat(recording, state, replacing: true)
    }

    /// The provider a new chat uses (`ModelRanking.chatPick`): the first ready row of this device in the list, else
    /// Apple's model while its row is in the list (the panel shows why it can't run). With Apple's row removed and
    /// nothing ready, a provider that is never available stands in, so a model not in the list is never used (D18; the
    /// wording comes with M5).
    private func chatProvider(_ providers: LanguageProviders) -> any LanguageProviding {
        env.ranking?.chatPick().provider ?? providers.onDevice
    }

    /// ⋯ Chat about this recording, the Summary section's button and `chat:<ref>`: the sheet (iPhone) or the
    /// inspector (Mac).
    private func openChat(_ recording: Recording, _ state: TranscriptViewState) {
        ensureChat(recording, state)
        #if os(macOS)
        // The inspector opens at its Chat tab (the same state as `MacSelection.chatOpen` and ⌘J).
        inspector.wrappedValue.setShowsChat(true)
        #else
        showsChat = true
        #endif
    }

    /// The iPhone's chat button at the foot of the Summary section: only when chat can run for this transcript (the
    /// ⋯ item opens the panel either way, which then says why it can't).
    private func sectionChat(_ recording: Recording, _ state: TranscriptViewState) -> (() -> Void)? {
        #if os(iOS)
        guard let providers = env.providers else { return nil }
        _ = providers.availabilityRevision
        // The same input the chat reads (filler-only turns have no text), from the turns decoded already.
        _ = env.ranking?.effective
        let availability = TranscriptChat.availability(recording: recording, turns: state.turns,
                                                       provider: chatProvider(providers))
        return availability == .available ? { openChat(recording, state) } : nil
        #else
        return nil
        #endif
    }

    /// Runs `present` once the iPhone's chat sheet has closed (at once when it isn't showing, and on the Mac, whose
    /// chat is an inspector): two sheets never show at once, so the chat closes before any other presentation from
    /// the transcript. The chat itself is kept.
    private func afterClosingChat(_ present: @escaping () -> Void) {
        #if os(macOS)
        // The Mac's chat is an inspector beside the transcript (also the new home's fallback, `ChatPresentation`).
        present()
        #else
        if showsChat {
            afterChat = present
            showsChat = false
        } else {
            present()
        }
        #endif
    }

    // MARK: Summary

    /// The stored summary when it is a ready one this build reads (Copy summary is offered only then).
    private func readySummary(_ recording: Recording) -> RecordingSummary? {
        if case .ready(let summary) = recording.storedSummary { return summary }
        return nil
    }

    /// Copy summary: the title as shown, then the summary as plain text (`SummaryCopy.plainText`); toast "Summary
    /// copied", which VoiceOver hears too.
    private func copySummary(_ recording: Recording) {
        guard let summary = readySummary(recording),
              let text = SummaryCopy.plainText(summary, title: recording.effectiveTitle) else { return }
        Pasteboard.copy(text)
        showToast(SummaryCopy.summaryCopied, announce: true)
    }

    private func startExport(_ recording: Recording) {
        guard let export = TranscriptCommands.export(recording, hideFillers: env.settings.removeFillers) else { return }
        exportItem = export
        isExporting = true
    }

    /// The share sheet for this recording (the chat closes first: one sheet at a time).
    private func openShareSheet(_ recording: Recording) {
        let request = ShareRequest(target: .recording(recordingID), title: recording.displayTitle)
        afterClosingChat { shareRequest = request }
    }

    private func delete(_ recording: Recording) {
        // Never under the recorder: a recording still being captured is thrown away with Discard on its own screen.
        guard recording.stage != .capturing else { return }
        let player = env.player
        if player.loadedURL == audioURL(recording) { player.stop() }
        Task {
            await env.coordinator.cancel(recordingID)
            perform {
                try env.store.delete(id: recordingID)
                router.popToLibrary()
            }
        }
    }

    // MARK: Helpers

    private var profileNames: [UUID: String] {
        Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    private var tagsByID: [UUID: Folder] {
        Dictionary(allTags.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func audioURL(_ recording: Recording) -> URL { env.paths.audioURL(fileName: recording.audioFileName) }

    private func loadAudio(_ recording: Recording) {
        let url = audioURL(recording)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? env.player.load(url: url)
    }

    private func markSeenIfNeeded(_ recording: Recording) {
        guard recording.stage == .ready, recording.hasUnseenResult else { return }
        try? env.store.markSeen(id: recordingID)
    }

    private func perform(_ work: () throws -> Void) {
        do { try work() } catch { errorMessage = NameSpeakerModel.message(for: error) }
    }

    /// `announce`: VoiceOver hears it too (a whole-transcript copy is announced by `TranscriptCommands.copy`).
    private func showToast(_ text: String, announce: Bool = false) {
        if announce { AccessibilityNotification.Announcement(text).post() }
        toast = nil
        Task {
            await Task.yield()
            toast = text
        }
    }
}


extension View {
    /// The transcript's reading column: 20 pt margins, at most 680 pt wide, centred. On the Mac it fills the pane,
    /// whose width the user sets with the divider (2026-12-18, Liam: "we dont want waste of space").
    func readingColumn() -> some View {
        #if os(macOS)
        let most = CGFloat.infinity
        #else
        let most: CGFloat = 680
        #endif
        return frame(maxWidth: most, alignment: .leading)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
    }

    #if os(macOS)
    /// Lines that stay above a transcript while it scrolls, on the pane's own surface with a hairline under them.
    func pinnedTranscriptHeader<Lines: View>(@ViewBuilder _ lines: () -> Lines) -> some View {
        macTopRow {
            VStack(alignment: .leading, spacing: 12) { lines() }
                .readingColumn()
                .padding(.top, 18)
                .padding(.bottom, 14)
                .overlay(alignment: .bottom) { Rectangle().fill(DS.Colour.divider).frame(height: 1) }
        }
    }

    /// `row` fixed above this view. It draws no background: the white pane under it shows
    /// (`MacTranscriptPaneLayout`, glass build of 2026-12-19).
    func macTopRow<Row: View>(@ViewBuilder _ row: () -> Row) -> some View {
        VStack(spacing: 0) {
            row()
            self
        }
    }
    #endif
}

/// Scroll state the follow logic reads but no view draws, kept out of `@State` values so a scroll never re-renders the
/// screen.
@MainActor
final class ScrollBookkeeping {
    var visibleIDs: Set<UUID> = []
    var viewportHeight: CGFloat = 0
    var playingTurnHeight: CGFloat = 0
    /// The header (speakers, tags with "Add tag") is still on screen: ⌘T can anchor the picker to "Add tag".
    var headerOnScreen = true
    var generation = 0
}

/// "Back to now" (redesign §4.12): a 36 pt glass capsule 10 pt above the bottom slot, pointing towards the playing
/// turn. Never shown while VoiceOver runs (`FollowPlayback.showsBackToNow`).
struct BackToNowButton: View {
    let direction: FollowPlayback.Direction
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: direction == .up ? "arrow.up" : "arrow.down")
                    .font(.system(size: 12, weight: .semibold))
                Text("Back to now")
                    .font(DS.Typo.callout14.weight(.medium))
            }
            .foregroundStyle(DS.Colour.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityLabel("Back to now")
        .accessibilityIdentifier(AX.Transcript.backToNow)
    }
}

extension EnvironmentValues {
    /// Called after a click or tap on a turn (or a pending paragraph) starts playback. The Mac's main window uses it
    /// to give the detail column keyboard focus, so Space keeps playing and pausing after a click.
    @Entry var transcriptPlaybackStarted: (() -> Void)? = nil
    /// Called after Return or Esc ends an in-place rename of the title (round 2, D1; `TranscriptHeadline`, restored in
    /// tranche 3b). The Mac's home puts the keyboard focus back (the transcript, or the timeline after a row's
    /// Rename…), which the field's end left nowhere.
    @Entry var transcriptTitleKeyboardEnd: (() -> Void)? = nil
    /// Until the glass build of 2026-12-19 the Mac's chat panel, shown or hidden across recordings. No transcript
    /// reads it now: chat is the inspector's Chat tab (`transcriptInspector`, whose `showsChat` is
    /// `MacSelection.chatOpen`).
    @Entry var transcriptChatPresented: Binding<Bool>? = nil
    /// The Mac's Settings at its Summaries tab ("Open Settings" under a chat whose model is not set up).
    @Entry var transcriptOpenSummariesSettings: (() -> Void)? = nil
    /// The Mac transcript's inspector (glass build of 2026-12-19): open or closed and its tab, kept across recordings
    /// (`MacSelection.inspector`, set by `MacHomeDetail`). Nil on the iPhone and wherever no inspector is offered.
    @Entry var transcriptInspector: Binding<TranscriptInspectorState>? = nil
    /// Whether the window is wide enough for the inspector beside the transcript (`MacHomeLayout.fit`). While false
    /// the inspector is not drawn beside it; only its Chat tab still shows when asked for, floating over the
    /// transcript pane's trailing edge (so ⌘J always does something).
    @Entry var transcriptInspectorFits: Bool = true
}

extension FocusedValues {
    /// Mac: the transcript on screen offers chat (`TranscriptView.offersChat`); View → Show Chat / Hide Chat reads it.
    @Entry var transcriptOffersChat: Bool?
}

/// Where the chat panel shows (`summaries-ui.md` "Decisions: chat UI"): on the iPhone a sheet with medium and large
/// detents that leaves the transcript usable up to medium; on the Mac the inspector's Chat tab (glass build of
/// 2026-12-19; the transcript draws `ChatPanel` there itself, so on the Mac this modifier only decides when the chat is
/// made). Both show on the ready layout only. The chat is made when the panel first shows (`ensureChat`): at once when
/// the user opens it, and on the Mac, arriving at a recording with the Chat tab open already, only once the selection
/// has rested there a moment, so arrowing through the list never decodes, indexes and prepares a chat for every row
/// it passes.
struct ChatPresentation: ViewModifier {
    let chat: TranscriptChat?
    @Binding var showsChat: Bool
    /// Mac: the inspector shows its Chat tab (`TranscriptInspectorState.showsChat`).
    var macShown: Bool = false
    /// Mac: bumped each time the Chat tab is opened while this transcript shows; the panel's field then takes the
    /// focus (not when the tab was already open on arrival).
    var macFocusRequest: Binding<Int> = .constant(0)
    @Binding var detent: PresentationDetent
    let ready: Bool
    /// Times in answers that play (O2).
    let citations: ChatCitationContext
    let onDismiss: () -> Void
    let onOpenSettings: (() -> Void)?
    let ensureChat: () -> Void
    /// New Chat (D18): a new chat, with the model the list picks now, replaces this one. Nil (a shared copy): New Chat
    /// clears the chat.
    var newChat: (() -> Void)? = nil

    /// Mac: how long the selection rests on a recording before its open Chat tab makes the chat.
    static let restDelay: Duration = .milliseconds(400)

    func body(content: Content) -> some View {
        #if os(macOS)
        let shown = ready && macShown
        content
            // Opened (⌘J, the Chat tab, ⋯), or ready again after processing: at once, with the field focused.
            .onChange(of: shown) { _, shown in
                if shown {
                    ensureChat()
                    macFocusRequest.wrappedValue += 1
                }
            }
            // Shown on arrival (the inspector stays open across recordings): after the selection rests. Choosing
            // another recording ends this view, which cancels the wait.
            .task {
                guard shown else { return }
                try? await Task.sleep(for: Self.restDelay)
                guard !Task.isCancelled else { return }
                ensureChat()
            }
        #else
        content
            .sheet(isPresented: Binding(get: { showsChat && ready }, set: { showsChat = $0 }), onDismiss: onDismiss) {
                Group {
                    if let chat {
                        ChatPanel(chat: chat, onDone: { showsChat = false }, onNewChat: newChat,
                                  answerText: citations.answerText, onPlayAt: citations.playAt,
                                  playbackURL: citations.audioURL)
                    }
                }
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
            }
        #endif
    }
}

/// What the chat panel needs for times in answers that play (O2): the recording's length (a time past it stays text),
/// whether its audio can play here now, its audio file (the iPhone header's play/pause) and what a chosen time does.
struct ChatCitationContext {
    let duration: TimeInterval
    let linked: Bool
    let audioURL: URL
    let playAt: (TimeInterval) -> Void

    var answerText: (String) -> AttributedString {
        { [duration, linked] text in ChatCitations.attributed(text, duration: duration, linked: linked) }
    }
}

/// Per-turn callbacks (by turn index). A shared transcript has no `chip` and no `changeSpeaker` (read-only turns).
struct TurnActions {
    var chip: ((Int) -> Void)?
    var play: (Int) -> Void
    var changeSpeaker: ((Int) -> Void)?
    var copyTurn: (Int) -> Void
    var copyText: (Int) -> Void
    /// V13: Start Section Here; nil where sections cannot be made (a shared transcript).
    var startSection: ((Int) -> Void)?
}

/// One stable reference the rows call through, refreshed with the latest callbacks on every list render,
/// so rows can skip re-rendering without holding stale closures.
@MainActor
final class TurnActionsBox {
    var current: TurnActions?
    func update(_ actions: TurnActions) -> Bool { current = actions; return true }
}

/// The ready turn list. It does not read the playback position itself: `NowPlayingProbe` does, and only writes
/// `nowPlaying` when the highlighted phrase changes (about once per phrase, not 20 times a second);
/// `PlayingTurnProbe` (in the screen) writes `playingTurn` once per turn. The shared transcript uses it too, with
/// `speakerActions` false (`sharing-ui.md` "Read-only turns").
/// The naming popover on the turn whose name was clicked, its arrow at the name (Mac; nothing on the iPhone).
private struct TurnNamingPopover: ViewModifier {
    @Binding var context: NameSpeakerContext?
    let isHere: Bool

    func body(content: Content) -> some View {
        #if os(macOS)
        content.background(alignment: .topLeading) {
            if isHere {
                Color.clear
                    .frame(width: 76, height: 18)
                    .padding(.leading, TurnRow.timeColumn + TurnRow.timeGap + TurnRow.textInset)
                    .namingPopover($context)
            }
        }
        #else
        content
        #endif
    }
}

struct TranscriptTurnList: View {
    let state: TranscriptViewState
    let removeFillers: Bool
    let audioURL: URL
    /// False without local audio or while a recording runs: timestamps are plain text, not "play from here".
    let canPlay: Bool
    let hits: [TranscriptViewState.TextSpan]
    let currentHit: TranscriptViewState.TextSpan?
    let playingTurn: Int?
    let flashTurn: Int?
    let actions: TurnActions
    /// False on a shared transcript: speaker names are plain text and there is no Change speaker.
    var speakerActions: Bool = true
    /// V13 (`tag-sections.md`): the recording's sections, drawn above their first turns, and what their dividers can do.
    var sections = RecordingSections()
    var sectionActions: SectionActions?
    var sectionTags: [TagOption] = []
    /// Mac: the naming popover on the turn `namingTurn`, under its name.
    var naming: Binding<NameSpeakerContext?> = .constant(nil)
    var namingTurn: UUID?
    let onPlayingTurnHeight: (CGFloat) -> Void
    @State private var nowPlaying: TranscriptViewState.TextSpan?
    @State private var box = TurnActionsBox()

    var body: some View {
        let _ = box.update(actions)
        let marked = state.markedTurnIndices
        let hitsByTurn = Dictionary(grouping: hits, by: \.turnIndex)
        let sectionStarts = TranscriptSections.starts(sections, turnStarts: state.turns.map(\.range.start))
        let sectionIndex = Dictionary(uniqueKeysWithValues: sections.sections.enumerated().map { ($1.id, $0) })
        LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(Array(state.turns.enumerated()), id: \.element.id) { i, turn in
                if let section = sectionStarts[i] {
                    SectionDivider(section: section, index: sectionIndex[section.id] ?? 0, tags: sectionTags,
                                   actions: sectionActions)
                        .id(section.id)
                }
                let speaker = state.speaker(forTurn: i)
                let showsSpeaker = speaker != nil
                    && (i == 0 || state.turns[i - 1].effectiveSpeakerKey != turn.effectiveSpeakerKey
                        || sectionStarts[i] != nil)
                TurnRow(content: TurnRowContent(
                            index: i,
                            speaker: speaker,
                            timestamp: state.timestamp(i),
                            spokenTime: DisplayFormat.spokenDuration(turn.range.start.rounded()),
                            text: state.displayText(i, removeFillers: removeFillers),
                            hasMark: marked.contains(i),
                            highlights: TurnHighlights(
                                nowPlaying: nowPlaying?.turnIndex == i ? nowPlaying?.range : nil,
                                searchHits: hitsByTurn[i]?.map(\.range) ?? [],
                                currentHit: currentHit?.turnIndex == i ? currentHit?.range : nil),
                            showsSpeaker: showsSpeaker,
                            isPlayingTurn: playingTurn == i,
                            flash: flashTurn == i,
                            canPlay: canPlay,
                            speakerActions: speakerActions),
                        actions: box)
                    .equatable()
                    .background {
                        if playingTurn == i {
                            GeometryReader { geo in
                                Color.clear
                                    .onAppear { onPlayingTurnHeight(geo.size.height) }
                                    .onChange(of: geo.size.height) { _, h in onPlayingTurnHeight(h) }
                            }
                        }
                    }
                    .modifier(TurnNamingPopover(context: naming, isHere: namingTurn == turn.id))
                    .id(turn.id)
            }
        }
        .scrollTargetLayout()
        .background {
            NowPlayingProbe(state: state, removeFillers: removeFillers, audioURL: audioURL, nowPlaying: $nowPlaying)
        }
    }
}

/// Observes the 20 Hz playback position and publishes the now-playing phrase only when it changes.
private struct NowPlayingProbe: View {
    let state: TranscriptViewState
    let removeFillers: Bool
    let audioURL: URL
    @Binding var nowPlaying: TranscriptViewState.TextSpan?
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let player = env.player
        let isActive = player.loadedURL == audioURL && (player.isPlaying || player.currentTime > 0)
        let span = isActive ? state.nowPlaying(at: player.currentTime, removeFillers: removeFillers) : nil
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: span, initial: true) { _, new in if nowPlaying != new { nowPlaying = new } }
    }
}

/// Observes the 20 Hz playback position and publishes the turn that holds it only when that turn changes (about
/// once a turn), while this recording's file is loaded and playing or paused part-way (a voice clip does not count).
struct PlayingTurnProbe: View {
    let turns: [Turn]
    let audioURL: URL
    @Binding var playingTurn: Int?
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let player = env.player
        let isActive = player.loadedURL == audioURL && player.playingClipID == nil
            && (player.isPlaying || player.currentTime > 0)
        let turn = isActive ? SpeakerTimeline.turnIndex(at: player.currentTime, in: turns) : nil
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: turn, initial: true) { _, new in if playingTurn != new { playingTurn = new } }
    }
}

/// Decodes the transcript blob once per change (the `transcript` accessor decodes on every read).
@MainActor
final class DocumentCache {
    private var data: Data?
    private var decoded: TranscriptDocument?

    func document(_ data: Data?) -> TranscriptDocument? {
        if data != self.data {
            self.data = data
            decoded = data.flatMap { try? TranscriptDocument.decode($0) }
        }
        return decoded
    }
}

/// The Copy menu's Share… file, built again only when the transcript, title, tags or Hide filler words change (the
/// toolbar is rebuilt once a turn while playing).
@MainActor
private final class ExportCache {
    private struct Key: Equatable {
        var document: TranscriptDocument
        var title: String?
        var tags: [String]
        var speakers: [String]
        var hideFillers: Bool
    }
    private var key: Key?
    private var value: TranscriptExport?

    func export(_ recording: Recording, document: TranscriptDocument?, tags: [Tag], hideFillers: Bool) -> TranscriptExport? {
        guard let document else { return nil }
        let next = Key(document: document, title: recording.effectiveTitle, tags: tags.map(\.name),
                       speakers: recording.sortedSpeakers.map(\.displayName), hideFillers: hideFillers)
        if next != key {
            key = next
            value = RecordingText.export(recording, document: document, tags: tags, hideFillers: hideFillers)
        }
        return value
    }
}

/// The section being named in the rename alert.
struct SectionRename: Equatable {
    var id: UUID
    var text: String
}
