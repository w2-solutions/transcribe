import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The shared transcript (`sharing-ui.md` "The shared transcript"), read-only, on both platforms: pushed over Shared with
/// me on the iPhone, the detail column on the Mac. A slimmer sibling of `TranscriptView` over a `SharedCopy` (not a
/// `Recording`): the title and "From Sam · Wed 18 Nov · 2:29 pm · 12:48", the read-only speakers line, "Update needed",
/// both summaries (`SharedSummarySection`), "Sam shared the summary only." at the summary level, then the turns
/// (`TranscriptTurnList` with `speakerActions` false). At the audio level the bottom slot holds the player (flat bars in
/// the speakers' colours: peaks are never sent) or the copy's audio banner (Download Now). ⋯ is `SharedTranscriptMenu`;
/// Copy (Share…, the Mac's Export…) is offered at the transcript and audio levels, built on `SharedCopyText`. Chat runs
/// on-device only. Never offered: rename, tags, the ask row, naming, colours, Delete, Share audio, Change speaker.
///
/// When the copy goes (withdrawn, the user's own Stop Receiving, another account), the screen closes as plain
/// navigation (`Router.dropGoneShared`, the Mac's sidebar); the root says why only for a server signal
/// (`SharingPrompts`), and the player stops.
struct SharedTranscriptView: View {
    let copyKey: String
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.transcriptPlaybackStarted) private var playbackStarted
    /// The Mac's inspector (glass build of 2026-12-19): a shared copy shows its Summary and Chat tabs only.
    @Environment(\.transcriptInspector) private var inspectorBinding
    @Environment(\.transcriptInspectorFits) private var inspectorFits
    @Environment(\.transcriptOpenSummariesSettings) private var openSummariesSettings

    @State private var cache = DocumentCache()
    @State private var exports = SharedExportCache()
    // Find in transcript
    @State private var isSearching = false
    @State private var query = ""
    @State private var hitIndex = 0
    @State private var searchFocusRequest = 0
    // Feedback
    @State private var toast: String?
    @State private var didCopy = false
    @State private var copyGeneration = 0
    @State private var errorMessage: String?
    @State private var isExporting = false
    @State private var exportItem: TranscriptExport?
    @State private var confirmingLeave = false
    // Playback
    @State private var follow = FollowPlayback()
    @State private var playingTurn: Int?
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var scroll = ScrollBookkeeping()
    @State private var flashTurn: Int?
    @State private var flashCount = 0
    @State private var slotPulse = 0
    // Chat: made when the panel first opens, never saved.
    @State private var chat: TranscriptChat?
    @State private var showsChat = false
    @State private var chatDetent: PresentationDetent = .medium
    /// iPhone: a presentation waiting for the chat sheet to close.
    @State private var afterChat: (() -> Void)?
    /// Mac: the inspector's state when the root hands no binding (closed until asked for).
    @State private var ownInspector = TranscriptInspectorState(isOpen: false)
    /// Mac: counts the times the Chat tab was opened while this copy showed; its field takes the focus on each.
    @State private var chatFocusRequest = 0

    /// The player's bars: flat (the sender's peaks are never sent), in the speakers' colours.
    static let flatPeaks: [Float] = [0.35, 0.35]

    var body: some View {
        Group {
            if let shared = env.sharedWithMe, let copy = shared.copy(key: copyKey) {
                content(copy, shared)
            } else {
                // Gone while on screen: the screen closes (iPhone) or the Mac's detail says why.
                #if os(macOS)
                Color.clear.macTranscriptPane(showsInspector: false, toolbar: { EmptyView() }, inspector: { EmptyView() })
                #else
                Color.clear.screenBackground()
                #endif
            }
        }
        .toast(toast, systemImage: "checkmark", id: AX.Transcript.copiedToast)
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil },
                                                            set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onDisappear {
            SharedTranscriptCommands.disappeared(copyKey)
            chat?.stop()
            if let url = env.sharedWithMe?.audioURL(copyKey: copyKey), env.player.loadedURL == url { env.player.pause() }
        }
        // The Mac's menu commands (Copy Transcript, Export Transcript…, Find) on this copy.
        .onReceive(NotificationCenter.default.publisher(for: SharedTranscriptCommands.didCopy)) { note in
            guard (note.object as? String) == copyKey, let words = note.userInfo?["text"] as? String else { return }
            showCopied(words)
        }
        .onReceive(NotificationCenter.default.publisher(for: SharedTranscriptCommands.exportRequest)) { note in
            guard (note.object as? String) == copyKey, let copy = env.sharedWithMe?.copy(key: copyKey) else { return }
            startExport(copy)
        }
        .onReceive(NotificationCenter.default.publisher(for: SharedTranscriptCommands.findRequest)) { note in
            guard (note.object as? String) == copyKey else { return }
            openFind()
        }
    }

    // MARK: Content

    private func content(_ copy: SharedCopy, _ shared: SharedWithMeCoordinator) -> some View {
        let document = cache.document(copy.transcriptData)
        let state = SharedTranscriptModel.viewState(document: document, speakers: copy.speakers ?? [],
                                                    duration: copy.duration)
        let sender = senderName(copy, shared)
        let title = Self.title(copy)
        let audio = shared.audioState(copyKey: copyKey)
        let url = shared.audioURL(copyKey: copyKey)
        let hasTranscript = copy.level?.includesTranscript == true && !copy.newerFormatOnly
        let citations = ChatCitationContext(
            duration: copy.duration,
            linked: ChatCitations.isLinked(canPlay: audio.playableURL != nil, recorderActive: env.recorder.isActive),
            audioURL: url,
            playAt: { t in playAt(t, copy: copy, state: state, audio: audio, url: url) })
        return ready(copy, state, audio: audio, url: url, sender: sender, hasTranscript: hasTranscript)
            .navigationTitle(title)
            .macWindowTitle(title, subtitle: SharingCopy.fromLine(sender, date: copy.createdAt))
            .inlineNavigationTitle()
            #if os(macOS)
            // The same pane as the user's own transcript (glass build of 2026-12-19): Share, Copy and ⋯ in the top
            // strip with the inspector toggle, and an inspector with Summary and Chat only.
            .macTranscriptPane(showsInspector: inspectorShown(copy, state), overlaysInspector: !inspectorFits) {
                macToolbar(copy, state, sender: sender, hasTranscript: hasTranscript)
            } inspector: {
                macInspector(copy, state, sender: sender, citations: citations)
            }
            #else
            .toolbar { toolbar(copy, state, sender: sender, hasTranscript: hasTranscript, audio: audio, url: url) }
            #endif
            .overlay(alignment: .topLeading) { if env.config.uiTesting { chatProbe } }
            .transcriptExporter(isPresented: $isExporting, export: exportItem) { errorMessage = $0 }
            .confirmationDialog(SharingCopy.leaveTitle(sender), isPresented: $confirmingLeave,
                                titleVisibility: .visible) {
                Button(SharingCopy.stopReceiving, role: .destructive) { leave(copy, sender: sender, shared) }
                    .accessibilityIdentifier(AX.SharedTranscript.Menu.leaveConfirm)
                Button(SharingCopy.cancel, role: .cancel) {}
            } message: {
                Text(SharingCopy(platform: .current).leaveMessage(sender))
            }
            .modifier(ChatPresentation(chat: chat, showsChat: $showsChat,
                                       macShown: inspector.wrappedValue.showsChat,
                                       macFocusRequest: $chatFocusRequest,
                                       detent: $chatDetent, ready: offersChat(copy, state),
                                       citations: citations,
                                       onDismiss: { if let next = afterChat { afterChat = nil; next() } },
                                       onOpenSettings: openSummariesSettings,
                                       ensureChat: { ensureChat(copy, state) }))
            #if os(macOS)
            .focusedSceneValue(\.transcriptOffersChat, offersChat(copy, state))
            #endif
            .onAppear {
                SharedTranscriptCommands.appeared(copyKey, title: title)
                // An opened copy's audio downloads by itself whatever its age (the iPhone's 30-day window).
                shared.transcriptOpened(copyKey: copyKey)
                loadAudio(url)
            }
            // The sender lowered the copy below the transcript (or another provider was chosen): the chat goes, with
            // the transcript lines it held (the panel hides itself through `ready`).
            .onChange(of: offersChat(copy, state)) { _, offered in
                guard !offered else { return }
                chat?.stop()
                chat = nil
                showsChat = false
            }
            .onChange(of: chat != nil, initial: true) { _, made in SharingTestStates.chatMade = made }
            .onChange(of: audio.playableURL != nil) { _, canPlay in
                // The download landed while this screen is open; never cut off another file that is playing.
                if canPlay, !env.player.isPlaying { loadAudio(url) }
            }
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: flashCount)
            #endif
    }

    /// The copy's title: the one the sender's recording shows (typed, else its automatic title), else its date.
    static func title(_ copy: SharedCopy) -> String {
        copy.title.flatMap { $0.isEmpty ? nil : $0 } ?? DisplayFormat.cardDate(copy.createdAt)
    }

    private func senderName(_ copy: SharedCopy, _ shared: SharedWithMeCoordinator) -> String {
        let name = shared.senders().first { $0.ownerKey == copy.ownerKey && $0.zoneName == copy.zoneName }?.senderName
        return SharedSenderItem(ownerKey: copy.ownerKey, zoneName: copy.zoneName, name: name).shownName
    }

    // MARK: Ready layout

    private func ready(_ copy: SharedCopy, _ state: TranscriptViewState, audio: SharedAudioState, url: URL,
                       sender: String, hasTranscript: Bool) -> some View {
        let removeFillers = env.settings.removeFillers
        let hits = isSearching ? state.searchHits(query, removeFillers: removeFillers) : []
        let current = hits.isEmpty ? nil : hits[Swift.min(hitIndex, hits.count - 1)]
        let player = env.player
        let playsHere = player.loadedURL == url && player.isPlaying && player.playingClipID == nil
        let canPlay = audio.playableURL != nil && !env.recorder.isActive
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(copy, state, sender: sender, hasTranscript: hasTranscript)
                if hasTranscript, !state.turns.isEmpty {
                    TranscriptTurnList(state: state, removeFillers: removeFillers, audioURL: url, canPlay: canPlay,
                                       hits: hits, currentHit: current, playingTurn: playingTurn,
                                       flashTurn: flashTurn,
                                       actions: turnActions(copy, state, audio: audio, url: url),
                                       speakerActions: false,
                                       onPlayingTurnHeight: { scroll.playingTurnHeight = $0 })
                        .padding(.top, 18)
                }
            }
            .readingColumn()
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollPosition($position)
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting { apply(.userScrolled, state) }
        }
        .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.05) { ids in
            scroll.visibleIDs = Set(ids)
            reportPlayingTurnVisibility(state)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in
            scroll.viewportHeight = height
        }
        .background {
            PlayingTurnProbe(turns: state.turns, audioURL: url, playingTurn: $playingTurn)
        }
        .onChange(of: playingTurn) { _, turn in
            reportPlayingTurnVisibility(state)
            apply(.playingTurnChanged(turn), state)
        }
        .onChange(of: playsHere) { _, playing in apply(playing ? .playbackStarted : .playbackPaused, state) }
        .onChange(of: voiceOverEnabled, initial: true) { _, on in apply(.voiceOver(on), state) }
        .onChange(of: current) { _, hit in
            guard let hit, state.turns.indices.contains(hit.turnIndex) else { return }
            apply(.searchStepped, state)
            withAnimation(reduceMotion ? nil : .snappy) {
                position.scrollTo(id: state.turns[hit.turnIndex].id, anchor: .center)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SharedTranscript.screen)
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
                                        current: hits.isEmpty ? nil : Swift.min(hitIndex, hits.count - 1),
                                        total: hits.count),
                                    canStep: !hits.isEmpty,
                                    onPrevious: { stepHit(-1, total: hits.count) },
                                    onNext: { stepHit(1, total: hits.count) },
                                    onClose: { closeFind() },
                                    focusRequest: searchFocusRequest)
            }
        }
        #if os(macOS)
        .pinnedTranscriptHeader { pinnedLines(copy, state, sender: sender, hasTranscript: hasTranscript) }
        #endif
        .safeAreaBar(edge: .bottom) {
            if copy.level == .audio {
                TranscriptPlayer(audioURL: url, peaks: Self.flatPeaks, duration: copy.duration, turns: state.turns,
                                 marks: [], slotForKey: { state.speaker($0)?.slot },
                                 showsPlayer: !env.recorder.isActive, slot: .shared(audio, copyKey),
                                 pulse: slotPulse, onScrub: { t in seeked(to: t, state) })
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onChange(of: query) { hitIndex = 0 }
        #if os(macOS)
        // The pane's own white surface shows (`MacTranscriptPaneLayout`).
        .scrollContentBackground(.hidden)
        #else
        .screenBackground()
        #endif
    }

    // MARK: Header

    private func header(_ copy: SharedCopy, _ state: TranscriptViewState, sender: String,
                        hasTranscript: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if copy.newerFormat {
                Text(SharingCopy.newerFormat)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.SharedTranscript.newerFormat)
                    .staticTextOnMac()
            }
            #if os(iOS)
            speakersLine(state, hasTranscript: hasTranscript)
            #endif
            if copy.level?.includesTranscript != true {
                Text(SharingCopy.summaryOnlyNote(sender))
                    .font(DS.Typo.subheadline)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.SharedTranscript.levelNote)
                    .staticTextOnMac()
            }
            // On the Mac, while the inspector shows, the summaries are on its Summary tab.
            if !inspectorShown(copy, state) {
                SharedSummarySection(copy: copy, senderName: sender,
                                     onChat: sectionChat(copy, state))
            }
        }
    }

    /// Read-only: plain chips, no naming, no colour menu.
    @ViewBuilder
    private func speakersLine(_ state: TranscriptViewState, hasTranscript: Bool) -> some View {
        let speakers = SharedTranscriptModel.shownSpeakers(state)
        if hasTranscript, !speakers.isEmpty {
            TranscriptSpeakersLine(speakers: speakers, onTap: nil)
        }
    }

    #if os(macOS)
    /// The title, "From Sam · …" and the speakers: they stay while the transcript scrolls, as on the user's own, in
    /// the same type as the user's own (`TranscriptHeadline`: 22 pt bold over the subtitle's size; the text styles
    /// used before drew 17 pt and 10 pt on the Mac).
    @ViewBuilder
    private func pinnedLines(_ copy: SharedCopy, _ state: TranscriptViewState, sender: String,
                             hasTranscript: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.title(copy))
                .scaledFont(size: 22, weight: .bold, relativeTo: .title2)
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AX.SharedTranscript.title)
                .staticTextOnMac()
            Text(Self.fromLine(copy, sender: sender))
                .font(DS.Typo.subheadline)
                .monospacedDigit()
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityIdentifier(AX.SharedTranscript.from)
                .staticTextOnMac()
        }
        speakersLine(state, hasTranscript: hasTranscript)
    }
    #endif

    // MARK: Toolbar

    #if os(iOS)
    @ToolbarContentBuilder
    private func toolbar(_ copy: SharedCopy, _ state: TranscriptViewState, sender: String, hasTranscript: Bool,
                         audio: SharedAudioState, url: URL) -> some ToolbarContent {
        // The title and "From Sam · date · length" in the bar's middle, as the user's own transcript has its title and
        // "date · length" there; the header below does not repeat them.
        ToolbarItem(placement: .principal) {
            barTitle(copy, sender: sender)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItemGroup(placement: .trailingBar) {
            moreMenu(copy, state, sender: sender, hasTranscript: hasTranscript)
            if hasTranscript, !state.turns.isEmpty {
                copyControl(copy, share: shareExport(copy, hasTranscript: hasTranscript))
            }
        }
    }
    #endif

    /// The Share… and Export… file of this copy (nil below the transcript level).
    private func shareExport(_ copy: SharedCopy, hasTranscript: Bool) -> TranscriptExport? {
        hasTranscript ? exports.export(copy, document: cache.document(copy.transcriptData),
                                       hideFillers: env.settings.removeFillers) : nil
    }

    /// ⋯ (the iPhone bar's, and the Mac toolbar group's).
    private func moreMenu(_ copy: SharedCopy, _ state: TranscriptViewState, sender: String,
                          hasTranscript: Bool) -> some View {
        SharedTranscriptMenu(
            hasTranscript: hasTranscript && !state.turns.isEmpty,
            hideFillers: Binding(get: { env.settings.removeFillers }, set: { env.settings.removeFillers = $0 }),
            senderName: sender,
            copy: copy,
            onFind: { openFind() },
            onChat: offersChat(copy, state) ? { openChat(copy, state) } : nil,
            onLeave: { afterClosingChat { confirmingLeave = true } },
            glass: Self.glassToolbar)
            .tint(DS.Colour.ink)
    }

    /// Copy (the transcript and audio levels).
    private func copyControl(_ copy: SharedCopy, share: TranscriptExport?, titles: Bool = true) -> some View {
        CopyControl(layout: .ready, didCopy: didCopy,
                    onCopy: { style in
                        SharedTranscriptCommands.copy(copy, style: style, hideFillers: env.settings.removeFillers)
                    },
                    share: Self.sharesInCopyMenu ? share : nil,
                    onExport: { afterClosingChat { startExport(copy) } },
                    onCopySummary: shownSummary(copy).map { summary in { copySummary(summary, copy: copy) } },
                    glass: Self.glassToolbar, showsTitle: titles)
            .tint(DS.Colour.ink)
    }

    // MARK: Mac pane: toolbar and inspector (glass build of 2026-12-19)

    /// The inspector's state: the root's (kept across recordings), else this view's own.
    private var inspector: Binding<TranscriptInspectorState> { inspectorBinding ?? $ownInspector }

    /// The inspector is drawn (Mac only): open, and beside the transcript when the window has room, else only at its
    /// Chat tab (floating over the pane). While it is not drawn the summaries are in the column, as before.
    private func inspectorShown(_ copy: SharedCopy, _ state: TranscriptViewState) -> Bool {
        #if os(macOS)
        let value = inspector.wrappedValue
        return value.isOpen && (inspectorFits || (value.tab == .chat && offersChat(copy, state)))
        #else
        return false
        #endif
    }

    #if os(macOS)
    /// As the user's own transcript's (`TranscriptView.macToolbar`): Share, Copy and ⋯ in one glass group, the
    /// inspector toggle in a second. The window toolbar's Chat item is gone: Chat is the inspector's tab.
    private func macToolbar(_ copy: SharedCopy, _ state: TranscriptViewState, sender: String,
                            hasTranscript: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            macToolbarRow(copy, state, sender: sender, hasTranscript: hasTranscript, titles: true)
            macToolbarRow(copy, state, sender: sender, hasTranscript: hasTranscript, titles: false)
        }
        .frame(maxWidth: MacHomeMetrics.toolbarReserve - GlassMetrics.barInset, alignment: .trailing)
    }

    private func macToolbarRow(_ copy: SharedCopy, _ state: TranscriptViewState, sender: String, hasTranscript: Bool,
                               titles: Bool) -> some View {
        let share = shareExport(copy, hasTranscript: hasTranscript)
        let shown = inspectorShown(copy, state)
        return HStack(spacing: 8) {
            GlassToolbarGroup {
                if let share, !state.turns.isEmpty {
                    ShareLink(item: share, preview: SharePreview(share.fileName)) {
                        GlassToolbarLabel(titles ? "Share" : nil, systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.plain)
                    .help("Share transcript")
                    .accessibilityLabel("Share transcript")
                    .accessibilityIdentifier(AX.Transcript.Menu.shareText)
                }
                if hasTranscript, !state.turns.isEmpty {
                    copyControl(copy, share: share, titles: titles)
                }
                moreMenu(copy, state, sender: sender, hasTranscript: hasTranscript)
            }
            GlassToolbarGroup {
                GlassToolbarButton(systemImage: "sidebar.right", isOn: shown,
                                   help: shown ? "Hide Inspector" : "Show Inspector", id: AX.Inspector.toggle) {
                    inspector.wrappedValue.isOpen = !shown
                }
                .disabled(!(shown || inspectorFits))
                .accessibilityValue(shown ? "On" : "Off")
            }
        }
    }

    /// Summary (both summaries, `SharedSummarySection`) and, where chat is offered for this copy, Chat. No Info: a
    /// shared copy has no people to name, tags, space or sections of the reader's own.
    private func macInspector(_ copy: SharedCopy, _ state: TranscriptViewState, sender: String,
                              citations: ChatCitationContext) -> some View {
        let tabs: [TranscriptInspectorTab] = offersChat(copy, state) ? [.summary, .chat] : [.summary]
        return TranscriptInspectorView(
            tab: Binding(get: { inspector.wrappedValue.tab }, set: { inspector.wrappedValue.tab = $0 }),
            tabs: tabs,
            summary: { SharedSummarySection(copy: copy, senderName: sender, onChat: nil, fillsTab: true) },
            info: { EmptyView() },
            chat: {
                if let chat {
                    ChatPanel(chat: chat, onOpenSettings: openSummariesSettings,
                              answerText: citations.answerText, onPlayAt: citations.playAt,
                              // Esc in an empty field closes the inspector, as it closed the panel (2026-12-18).
                              onClose: { inspector.wrappedValue.setShowsChat(false) },
                              focusRequest: chatFocusRequest, showsHeader: false)
                }
            })
    }
    #endif

    #if os(iOS)
    /// The iPhone bar's title: the copy's title over "From Sam · Wed 18 Nov · 2:29 pm" (`sharing-ui.md`'s header line;
    /// the length is left out, since beside ⋯ and Copy the bar has no room for it), centred, in the fonts of the user's
    /// old toolbar title of the user's own transcript (removed at the swap, 2026-12-16), read-only.
    private func barTitle(_ copy: SharedCopy, sender: String) -> some View {
        VStack(spacing: 0) {
            Text(Self.title(copy))
                .font(.headline)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AX.SharedTranscript.title)
            Text(barSubtitle(copy, sender: sender))
                .font(.caption)
                .foregroundStyle(DS.Colour.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityIdentifier(AX.SharedTranscript.from)
        }
    }

    /// "From Sam · Wed 18 Nov · 2:29 pm" under a title; under a copy with none (the bar then shows the date as the
    /// title) "From Sam · 0:24", so the date never shows twice, as `TranscriptHeading.subtitle` does for the user's own.
    private func barSubtitle(_ copy: SharedCopy, sender: String) -> String {
        if copy.title?.isEmpty == false { return SharingCopy.fromLine(sender, date: copy.createdAt) }
        return SharingCopy.from([sender]) + " · " + DisplayFormat.duration(copy.duration)
    }
    #endif

    /// "From Sam · Wed 18 Nov · 2:29 pm · 0:20" (the Mac's header).
    private static func fromLine(_ copy: SharedCopy, sender: String) -> String {
        SharingCopy.fromLine(sender, date: copy.createdAt) + " · " + DisplayFormat.duration(copy.duration)
    }

    #if os(macOS)
    private static let sharesInCopyMenu = false
    private static let glassToolbar = true
    #else
    private static let sharesInCopyMenu = true
    private static let glassToolbar = false
    #endif

    // MARK: Turns and playback

    private func turnActions(_ copy: SharedCopy, _ state: TranscriptViewState, audio: SharedAudioState,
                             url: URL) -> TurnActions {
        TurnActions(
            chip: nil,
            play: { i in playFrom(i, state: state, audio: audio, url: url) },
            changeSpeaker: nil,
            copyTurn: { i in
                guard state.turns.indices.contains(i) else { return }
                Pasteboard.copy(SharedCopyText.copyTurn(SharedCopyText.Source(copy), turn: state.turns[i],
                                                        hideFillers: env.settings.removeFillers))
                showToast("Copied", announce: true)
            },
            copyText: { i in
                Pasteboard.copy(state.displayText(i, removeFillers: env.settings.removeFillers))
                showToast("Copied", announce: true)
            })
    }

    /// Tap a turn: play from its start, or pause the turn playing now. Without the audio here the bottom slot pulses
    /// and VoiceOver reads where the audio is (below the audio level there is no slot, so nothing happens).
    private func playFrom(_ i: Int, state: TranscriptViewState, audio: SharedAudioState, url: URL) {
        guard state.turns.indices.contains(i), !env.recorder.isActive else { return }
        guard audio.playableURL != nil else {
            slotPulse += 1
            if let text = env.copy.sharedAudioBanner(audio)?.text { AccessibilityNotification.Announcement(text).post() }
            return
        }
        let player = env.player
        flash(i)
        if playingTurn == i, player.loadedURL == url, player.isPlaying, player.playingClipID == nil {
            player.pause()
            return
        }
        loadAudio(url)
        player.seek(to: state.turns[i].range.start)
        apply(.tappedTurn(i), state)
        apply(.playingTurnVisibility(visible: true, isBelow: false), state)
        player.play()
        playbackStarted?()
    }

    /// A time in a chat answer: as `playFrom`, from that time (`TranscriptView.playAt`).
    private func playAt(_ time: TimeInterval, copy: SharedCopy, state: TranscriptViewState, audio: SharedAudioState,
                        url: URL) {
        switch ChatCitations.choice(canPlay: audio.playableURL != nil, recorderActive: env.recorder.isActive) {
        case .ignore:
            return
        case .cannotPlay:
            slotPulse += 1
            if let text = env.copy.sharedAudioBanner(audio)?.text { AccessibilityNotification.Announcement(text).post() }
            return
        case .play:
            break
        }
        let player = env.player
        loadAudio(url)
        let end = player.duration > 0 ? Swift.min(copy.duration, player.duration) : copy.duration
        let start = ChatCitations.playStart(time, duration: end)
        player.seek(to: start)
        seeked(to: start, state)
        player.play()
        playbackStarted?()
        #if os(iOS)
        if showsChat, chatDetent != .medium { chatDetent = .medium }
        #endif
    }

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

    private func loadAudio(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? env.player.load(url: url)
    }

    private func apply(_ event: FollowPlayback.Event, _ state: TranscriptViewState) {
        var next = follow
        let target = next.handle(event)
        if next != follow { follow = next }
        if let target { scrollToTurn(target, state) }
    }

    private func seeked(to time: TimeInterval, _ state: TranscriptViewState) {
        let turn = SpeakerTimeline.turnIndex(at: time, in: state.turns)
        apply(.scrubbed(to: turn), state)
        if playingTurn != turn { playingTurn = turn }
    }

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

    private func scrollToTurn(_ i: Int, _ state: TranscriptViewState) {
        guard state.turns.indices.contains(i) else { return }
        let id = state.turns[i].id
        let tall = scroll.viewportHeight > 0 && scroll.playingTurnHeight > scroll.viewportHeight * 0.7
        let anchor: UnitPoint = tall ? .top : UnitPoint(x: 0.5, y: 0.3)
        if reduceMotion {
            position.scrollTo(id: id, anchor: anchor)
        } else {
            withAnimation(.smooth(duration: 0.35)) { position.scrollTo(id: id, anchor: anchor) }
        }
    }

    // MARK: Find

    private func openFind() {
        withAnimation(reduceMotion ? nil : .snappy) { isSearching = true }
        searchFocusRequest += 1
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

    // MARK: Copy, export, leave

    private func showCopied(_ words: String) {
        showToast(words)
        withAnimation(reduceMotion ? nil : .snappy) { didCopy = true }
        copyGeneration += 1
        let generation = copyGeneration
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard copyGeneration == generation else { return }
            withAnimation(reduceMotion ? nil : .snappy) { didCopy = false }
        }
    }

    private func startExport(_ copy: SharedCopy) {
        guard let document = cache.document(copy.transcriptData) else { return }
        exportItem = SharedCopyText.export(SharedCopyText.Source(copy), document: document,
                                           hideFillers: env.settings.removeFillers)
        isExporting = true
    }

    /// The summary the section shows first (the recipient's own, else the sender's), when it is a ready one.
    private func shownSummary(_ copy: SharedCopy) -> RecordingSummary? {
        if case .ready(let own) = RecordingSummary.read(env.sharedWithMe?.ownSummary(of: copy)?.summaryData) { return own }
        if case .ready(let sent) = ShareCopyContent.readSentSummary(copy.summaryData) { return sent }
        return nil
    }

    private func copySummary(_ summary: RecordingSummary, copy: SharedCopy) {
        guard let text = SummaryCopy.plainText(summary, title: Self.title(copy)) else { return }
        Pasteboard.copy(text)
        showToast(SummaryCopy.summaryCopied, announce: true)
    }

    /// Stop Receiving from this copy's sender (every zone of that owner, usually one): asked first; then the screen
    /// closes with the sender and the root says "You stopped receiving recordings from Sam.".
    private func leave(_ copy: SharedCopy, sender: String, _ shared: SharedWithMeCoordinator) {
        let owner = copy.ownerKey
        let zones = shared.sections().first { $0.ownerKey == owner }?.zoneNames ?? [copy.zoneName]
        Task {
            do {
                var left = false
                for zone in zones {
                    if try await shared.leave(ownerKey: owner, zoneName: zone) { left = true }
                }
                if left { SharingNavigation.shared.showLeft(sender) }
            } catch {
                errorMessage = SharingCopy.couldntLeave
            }
        }
    }

    private func showToast(_ text: String, announce: Bool = false) {
        if announce { AccessibilityNotification.Announcement(text).post() }
        toast = nil
        Task {
            await Task.yield()
            toast = text
        }
    }

    // MARK: Chat

    /// Chat about a copy: the transcript level or higher with turns, on a device with model providers whose Apple row
    /// is in its list (only Apple's model on this device chats about another person's transcript, `model-providers.md`
    /// §4 "Shared copies"). The panel says why when it can't run.
    private func offersChat(_ copy: SharedCopy, _ state: TranscriptViewState) -> Bool {
        let appleRow = env.ranking?.hasOwnAppleRow == true
        return SharedTranscriptModel.offersChat(level: copy.level, hasTurns: !state.turns.isEmpty,
                                                provider: appleRow ? env.providers?.onDevice.kind : nil)
    }

    /// UI-test runs only (`AX.SharedTranscript.chatProbe`): whether a chat is held and its panel asked for.
    private var chatProbe: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Chat state")
            .accessibilityValue((chat != nil ? "chat" : "noChat") + " "
                                + (showsChat || inspector.wrappedValue.showsChat ? "open" : "closed"))
            .accessibilityIdentifier(AX.SharedTranscript.chatProbe)
    }

    private func chatSource(_ copy: SharedCopy) -> ChatTranscript.Source {
        ChatTranscript.source(sharedCopyKey: copy.key, title: Self.title(copy), createdAt: copy.createdAt,
                              duration: copy.duration, transcriptData: copy.transcriptData, language: copy.language,
                              speakers: copy.speakers ?? [])
    }

    private func ensureChat(_ copy: SharedCopy, _ state: TranscriptViewState) {
        guard chat == nil, let providers = env.providers, offersChat(copy, state) else { return }
        chat = TranscriptChat(shared: chatSource(copy), turns: state.turns, summary: shownSummary(copy),
                              provider: providers.onDevice, jobs: env.summaries)
    }

    private func openChat(_ copy: SharedCopy, _ state: TranscriptViewState) {
        ensureChat(copy, state)
        #if os(macOS)
        // The inspector opens at its Chat tab (the same state as `MacSelection.chatOpen` and ⌘J).
        inspector.wrappedValue.setShowsChat(true)
        #else
        showsChat = true
        #endif
    }

    /// The iPhone's chat button under the summaries, only while chat can run for this copy.
    private func sectionChat(_ copy: SharedCopy, _ state: TranscriptViewState) -> (() -> Void)? {
        #if os(iOS)
        guard let providers = env.providers, offersChat(copy, state) else { return nil }
        _ = providers.availabilityRevision
        let availability = TranscriptChat.availability(shared: chatSource(copy), turns: state.turns,
                                                       provider: providers.onDevice)
        return availability == .available ? { openChat(copy, state) } : nil
        #else
        return nil
        #endif
    }

    /// Runs `present` once the iPhone's chat sheet has closed (one sheet at a time), at once otherwise.
    private func afterClosingChat(_ present: @escaping () -> Void) {
        if showsChat {
            afterChat = present
            showsChat = false
        } else {
            present()
        }
    }
}

private extension SharedCopy {
    /// A copy in a newer format with no old copy (a placeholder): nothing to read yet.
    var newerFormatOnly: Bool { newerFormat && transcriptData == nil }
}

/// The Copy menu's Share… file of a copy, built again only when the copy or Hide filler words change.
@MainActor
final class SharedExportCache {
    private struct Key: Equatable {
        var hash: String
        var title: String?
        var hideFillers: Bool
    }
    private var key: Key?
    private var value: TranscriptExport?

    func export(_ copy: SharedCopy, document: TranscriptDocument?, hideFillers: Bool) -> TranscriptExport? {
        guard let document else { return nil }
        let next = Key(hash: copy.contentHash, title: copy.title, hideFillers: hideFillers)
        if next != key {
            key = next
            value = SharedCopyText.export(SharedCopyText.Source(copy), document: document, hideFillers: hideFillers)
        }
        return value
    }
}

/// What the fake sender's UI-test hooks wait for (`TRANSCRIBE_SHARING_WITHDRAW_WHEN`): a shared copy's chat was made
/// (`chat`), and how many senders have copies among the iPhone home's rows (`listed`, set by `HomeView`). Read only
/// there.
@MainActor
enum SharingTestStates {
    static var chatMade = false
    static var entrySenders = 0
}

/// The shared transcript's commands (`TranscriptCommands` for a copy): Copy, Copy as Text, Export and Find from the
/// Mac's menus on the copy on screen, by copy key, and which copies are on screen (with their titles), so a withdrawal
/// is announced only for a copy the user is looking at (`sharing-ui.md` "Withdrawn").
@MainActor
enum SharedTranscriptCommands {
    static let didCopy = Notification.Name("ai.w2solutions.transcribe.sharedTranscriptDidCopy")
    static let exportRequest = Notification.Name("ai.w2solutions.transcribe.sharedTranscriptExportRequest")
    static let findRequest = Notification.Name("ai.w2solutions.transcribe.sharedTranscriptFindRequest")

    /// Copies on screen: key → title.
    private static var shown: [String: String] = [:]
    /// The copy that left the screen last, and when: the Mac's detail can go in the same update that removes its
    /// sender (the sidebar falls back), before the root reads the removal.
    private static var lastShown: (key: String, title: String, at: Date)?

    static func appeared(_ key: String, title: String) { shown[key] = title }

    static func disappeared(_ key: String) {
        if let title = shown.removeValue(forKey: key) { lastShown = (key, title, Date()) }
    }

    /// The copies on screen now (and one that left in the last 2 s), with their titles.
    static func onScreen() -> [String: String] {
        var all = shown
        if let last = lastShown, Date().timeIntervalSince(last.at) < 2, all[last.key] == nil { all[last.key] = last.title }
        return all
    }

    static func isShown(_ key: String) -> Bool { shown[key] != nil }

    /// A shared transcript is on screen (UI tests' `TRANSCRIBE_SHARING_WITHDRAW_WHEN=open`).
    static var anyShown: Bool { !shown.isEmpty }

    /// Copies a copy's transcript (with speakers and times, or the text only; Hide filler words applies), with the
    /// same feedback as the user's own transcripts: VoiceOver hears it, and an open transcript of it shows the toast.
    @discardableResult
    static func copy(_ copy: SharedCopy, style: TranscriptCopy.Style, hideFillers: Bool) -> Bool {
        guard let document = copy.transcriptData.flatMap({ try? TranscriptDocument.decode($0) }) else { return false }
        let text = SharedCopyText.copy(SharedCopyText.Source(copy), document: document, style: style,
                                       hideFillers: hideFillers)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        Pasteboard.copy(text)
        let words = TranscriptCommands.copiedText(style, hasSpeakers: document.turns.contains { $0.effectiveSpeakerKey != nil })
        AccessibilityNotification.Announcement(words).post()
        NotificationCenter.default.post(name: didCopy, object: copy.key, userInfo: ["text": words])
        return true
    }

    @discardableResult
    static func requestExport(_ key: String) -> Bool {
        guard isShown(key) else { return false }
        NotificationCenter.default.post(name: exportRequest, object: key)
        return true
    }

    @discardableResult
    static func requestFind(_ key: String) -> Bool {
        guard isShown(key) else { return false }
        NotificationCenter.default.post(name: findRequest, object: key)
        return true
    }
}

extension AppEnvironment {
    /// Space and Playback → Play/Pause on a shared copy: plays or pauses its own audio once it is here.
    @discardableResult
    func toggleSharedPlayback(of key: String) -> Bool {
        guard let shared = sharedWithMe, let url = shared.audioState(copyKey: key).playableURL else { return false }
        if player.loadedURL != url {
            guard (try? player.load(url: url)) != nil else { return false }
        }
        player.toggle()
        return true
    }
}
