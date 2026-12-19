import Combine
import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// Recordings, the new home (redesign of 2026-12-16; board Main and A2-Mac; `home-timeline.md`): the space switcher
/// with the ⋯ menu, the Now card, and one timeline of the user's recordings and those shared with them, under relative
/// date headings (Today, Yesterday, this week's days, Last week, Earlier this month, then months;
/// `TimelineDateSections`). The iPhone shows it in `TabShell`'s first tab, the Mac in `MacHomeView`.
///
/// The rows come from `TimelineModel` over the library (`@Query`) and, under All only, the copies in `Sharing.store`
/// (`SharedWithMeCoordinator.sections()`; read only, nothing is copied). The place (All or a space) is
/// `AppSettings.selectedSpaceID`; Show (Everything, Mine, Shared with me) is kept for the session only.
///
/// The list is made only when something it is made from changes (`HomeTimelineMemo`: a library save, the day, the
/// place and Show, the shared copies, who a recording is shared with, a dismissed ask), and each row is drawn again
/// only when its own entry changed (`HomeTimelineRowCell`, equatable); a row's live status is read by the row itself
/// (smooth scrolling, 2026-12-17; `home-scroll.md`). The iPhone's tab and screen are called Home since 2026-12-17.
///
/// Glass build of 2026-12-19 (boards P-Home and P-Home-First; `iphone-glass.md`): until a space exists the header is a
/// plain "Home" title (the switcher takes its place with the first space) and New Space… is in the ⋯ menu; an empty
/// library shows the first-run home (the promise, three steps, the setup card, "Tap to start your first recording"
/// and "or import an audio file"); a row's Yes shows the naming payoff toast.
struct HomeView: View {
    /// What a tap on a row opens.
    enum Opening: Equatable {
        case recording(UUID)
        /// A shared copy, by its `SharedItem.key`.
        case shared(String)
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    /// The naming payoff toast's host (`discardUndoHost`, at the root); nil where none is above.
    @Environment(\.showNamingPayoff) private var showNamingPayoff
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query private var profiles: [VoiceProfile]

    @State private var whose: WhoseFilter = .all
    @State private var toast: HomeToastMessage?
    @State private var tagPicker: HomeTagPicker?
    @State private var shareRequest: ShareRequest?
    @State private var pendingDelete: UUID?
    @State private var moving: UUID?
    @State private var leaving: SharedSection?
    @State private var alert: HomeAlert?
    @State private var isShowingAlwaysOnConsent = false
    @State private var isImporterPresented = false
    /// "New Space…" in the ⋯ menu.
    @State private var isShowingNewSpace = false
    @State private var importer = HomeImport.shared
    /// Which parts of the Now card show, so its row is laid out again when they change (`NowCardKindProbe`).
    @State private var nowCardKind = ""
    /// The list, kept until what it is made from changes.
    @State private var memo = HomeTimelineMemo()
    /// The recordings by id, kept with the same saves.
    @State private var byID = LibraryViewCache<HomeRecordingsKey, [UUID: Recording]>()
    /// Saves of the library's context, counted a turn of the main queue later (the `@Query` arrays then hold them).
    @State private var librarySaves = 0
    /// Bumped at midnight, so the headings ("Today", "Yesterday") move on with the day.
    @State private var dayChanges = 0

    private let onOpen: ((Opening) -> Void)?
    private let selectedItemID: String?

    /// - Parameters:
    ///   - onOpen: what a tap opens; nil (the iPhone) pushes the transcript on the router's stack. The Mac's home
    ///     passes its own, to show it in the right pane.
    ///   - selectedItemID: the row drawn selected (`TimelineItem.id`; the Mac's right pane).
    init(onOpen: ((Opening) -> Void)? = nil, selectedItemID: String? = nil) {
        self.onOpen = onOpen
        self.selectedItemID = selectedItemID
    }

    var body: some View {
        let spaces = Spaces.items(folders)
        let place = HomeScreen.place(selection: env.settings.spaceSelection, spaces: spaces)
        let list = timeline(place: place, spaces: spaces)
        content(list, place: place, spaces: spaces)
            .safeAreaInset(edge: .top, spacing: 0) { header(place: place, spaces: spaces) }
            .modifier(HomeSheets(env: env, router: router, recordings: recordings, tagPicker: $tagPicker,
                                 shareRequest: $shareRequest, pendingDelete: $pendingDelete, moving: $moving,
                                 leaving: $leaving, alert: $alert,
                                 isShowingAlwaysOnConsent: $isShowingAlwaysOnConsent,
                                 isImporterPresented: $isImporterPresented, spaces: spaces,
                                 onImported: { open(.recording($0)) }))
            .modifier(HomeToastHost(message: toast))
            .copyFeedbackToast()
            // ⋯ → New Space…: the sheet the switcher's "+" opens; the new space is chosen, as there.
            .sheet(isPresented: $isShowingNewSpace) {
                NewSpaceSheet { id in
                    isShowingNewSpace = false
                    if let id { env.settings.selectedSpaceID = id }
                }
            }
            .onChange(of: importer.pickerRequested, initial: true) { _, requested in
                guard requested else { return }
                importer.pickerRequested = false
                isImporterPresented = true
            }
            // Show asked for from elsewhere (an accepted share, a sender in People, the `shared` launch route): at All.
            .onChange(of: router.homeWhoseRequest, initial: true) { _, request in
                guard let request else { return }
                router.homeWhoseRequest = nil
                env.settings.selectedSpaceID = nil
                whose = request
            }
            // UI tests' `TRANSCRIBE_SHARING_WITHDRAW_WHEN=listed`: the senders whose copies show as rows here (the
            // removed Shared with me entry row set it until the swap).
            .onChange(of: list.sendersShown, initial: true) { _, n in SharingTestStates.entrySenders = n }
            // Every save of the library (here, by processing or by sync) makes the list again; the next turn of the main
            // queue, so the `@Query` arrays already hold the change (as Search's).
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave, object: env.store.context)
                .receive(on: DispatchQueue.main)) { _ in librarySaves &+= 1 }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .receive(on: DispatchQueue.main)) { _ in dayChanges &+= 1 }
            .onChange(of: place.scope) { _, scope in
                // Show applies under All only; a space shows its own recordings.
                if !HomeScreen.offersWhose(scope) { whose = .all }
            }
            .screenBackground()
            .navigationTitle("Home")
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Home.screen)
    }

    // MARK: Header

    /// The title, then the round ⋯ button (`home-timeline.md` "Recordings tab", 1). The title is a plain "Home" until
    /// a space exists (board P-Home-First), then the space switcher filling the width.
    private func header(place: HomePlace, spaces: [SpaceItem]) -> some View {
        let known = Set(spaces.map(\.id))
        return HStack(alignment: .center, spacing: 8) {
            if Self.showsPlainTitle(spaces) {
                Text(Self.plainTitle)
                    .scaledFont(size: 34, weight: .bold, relativeTo: .largeTitle)
                    .tracking(-0.4)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(AX.Home.title)
                    // What the switcher does when its spaces change: a stored choice with no space left is All.
                    .onAppear {
                        if let fallback = HomeScreen.fallbackSelection(env.settings.spaceSelection, spaces: spaces) {
                            env.settings.spaceSelection = fallback
                        }
                    }
            } else {
                SpaceSwitcherView(showsNewButton: true,
                                  hasRecordingInNoSpace: Spaces.anyInNoSpace(recordings.lazy.map(\.spaceID),
                                                                             known: known))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            moreMenu(place: place)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background { DS.Colour.ground.ignoresSafeArea(edges: .top) }
    }

    /// The plain title's word, and when it shows: the iPhone with no space yet. (The Mac has no title row here.)
    private static let plainTitle = "Home"
    private static func showsPlainTitle(_ spaces: [SpaceItem]) -> Bool {
        #if os(iOS)
        spaces.isEmpty
        #else
        false
        #endif
    }

    private func moreMenu(place: HomePlace) -> some View {
        let alwaysOn = alwaysOnAction
        return Menu {
            ForEach(HomeScreen.moreItems(scope: place.scope, alwaysOn: alwaysOn), id: \.self) { item in
                moreItem(item, alwaysOn: alwaysOn)
            }
            // New Space…: the only way to the first space now that the plain title has no "+" (glass build).
            Divider()
            Button(SpacesCopy.newSpaceButton, systemImage: "plus") { isShowingNewSpace = true }
                .accessibilityIdentifier(AX.Home.More.newSpace)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: 44, height: 44)
                .glassDisc()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .tint(DS.Colour.ink)
        .accessibilityLabel("More")
        .accessibilityIdentifier(AX.Home.more)
    }

    @ViewBuilder private func moreItem(_ item: HomeScreen.MoreItem, alwaysOn: HomeScreen.AlwaysOnAction?) -> some View {
        switch item {
        case .importAudio:
            Button(item.title, systemImage: "square.and.arrow.down") { isImporterPresented = true }
                .disabled(importer.isImporting)
                .accessibilityIdentifier(AX.Home.More.importAudio)
        case .alwaysOn:
            Button(item.title, systemImage: "ear") { runAlwaysOn(alwaysOn) }
                .accessibilityIdentifier(AX.Home.More.alwaysOn)
        case .whose:
            Picker(selection: $whose) {
                ForEach(WhoseFilter.menuChoices, id: \.self) { choice in
                    Text(choice.title)
                        .tag(choice)
                        .accessibilityIdentifier(AX.Home.More.whose(choice.slug))
                }
            } label: {
                Label(item.title, systemImage: "line.3.horizontal.decrease")
            }
            .pickerStyle(.menu)
        }
    }

    // MARK: The list

    @ViewBuilder
    private func content(_ timeline: HomeTimelineContent, place: HomePlace, spaces: [SpaceItem]) -> some View {
        let setupShown = recordings.isEmpty && ModelsCard.isShown(env.models)
        let recordingsByID = byID.value(for: HomeRecordingsKey(saves: librarySaves, count: recordings.count)) {
            Dictionary(recordings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        let handlers = rowHandlers
        List {
            // What sits above the timeline is one row that is always there: the Now card (a `Group` that is empty
            // when nothing is live), the setup card and the empty state each came and went as rows of their own, and
            // UIKit's collection view asserted on a delete ("attempt to delete item 1 from section 0 which only
            // contains 1 items"), which ended the app (G3, 2026-12-16).
            VStack(spacing: 0) {
                NowCardView()
                    .environment(\.homeIsImporting, importer.isImporting)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                // An empty library while the speech models get ready or failed to load: the full setup card (the Now
                // card shows setup only with recordings; `NowCard.resolve`). Moved from the old Library at the swap.
                if Self.showsFirstRun(libraryIsEmpty: recordings.isEmpty, scope: place.scope, whose: whose) {
                    // Board P-Home-First: the promise, the three steps, the setup card, then the nudge to the key.
                    firstRun(setupShown: setupShown)
                } else {
                    if setupShown {
                        ModelsCard()
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                    }
                    if timeline.isEmpty {
                        emptyState(place: place, setupShown: setupShown)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .homePlainRow()
            // A new identity when the card's parts change: the List did not grow the row when the card appeared in it.
            // (The empty state and the setup card share the row, so they join its identity too.)
            .id("now." + nowCardKind + (timeline.isEmpty ? ".empty" : "") + (setupShown ? ".setup" : ""))
            ForEach(timeline.sections) { section in
                Section {
                    ForEach(section.entries) { entry in
                        HomeTimelineRowCell(entry: entry, recording: entry.recordingID.flatMap { recordingsByID[$0] },
                                            spaces: spaces, isSelected: selectedItemID == entry.id,
                                            handlers: handlers)
                            .equatable()
                            .padding(.horizontal, 16)
                            .padding(.vertical, 5)
                            .homePlainRow()
                    }
                } header: {
                    heading(section)
                }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .background {
            NowCardKindProbe(kind: $nowCardKind)
                .environment(\.homeIsImporting, importer.isImporting)
        }
        .modifier(HomePullToSync())
        .accessibilityIdentifier(AX.Home.timeline)
    }

    /// "Today" · "1", "Yesterday" · "3": every heading with its count.
    private func heading(_ section: HomeTimelineSection) -> some View {
        SectionHeading(section.heading, trailing: "\(section.count)", style: .timeline, id: AX.Home.section(section.index))
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colour.ground)
            .listRowInsets(EdgeInsets())
    }

    /// What the rows' actions hand back to the screen. The rows leave these out of their comparison: each only sets
    /// the screen's state or calls the store, whichever draw made it.
    private var rowHandlers: HomeRowHandlers {
        HomeRowHandlers(
            open: { open($0) },
            tags: { tagPicker = HomeTagPicker(mode: .apply(recordingID: $0)) },
            share: { shareRequest = ShareRequest(target: .recording($0), title: $1) },
            rename: { rename($0) },
            move: { move($0, to: $1) },
            askMove: { moving = $0 },
            delete: { pendingDelete = $0 },
            error: { show($0) },
            answer: { answer($0, $1) },
            leave: { leaving = section(ofOwner: $0) })
    }

    /// "No recordings yet", "Nothing in Work yet", "Nothing shared with you yet".
    private func emptyState(place: HomePlace, setupShown: Bool) -> some View {
        let state = TimelineModel.emptyState(scope: place.scope, whose: whose, spaceName: place.spaceName,
                                             setupShown: setupShown)
        return VStack(spacing: 8) {
            Text(state.title)
                .scaledFont(size: 20, weight: .semibold, relativeTo: .title3)
                .foregroundStyle(DS.Colour.ink)
            if let message = state.message {
                Text(message)
                    .scaledFont(size: 15, relativeTo: .subheadline)
                    .foregroundStyle(DS.Colour.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.top, 72)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Home.empty)
    }

    // MARK: The first-run home

    /// The first-run home shows on the iPhone while the library holds no recording at all, under All with Show at
    /// Everything (an empty space or "Shared with me" keeps its own line).
    private static func showsFirstRun(libraryIsEmpty: Bool, scope: TimelineScope, whose: WhoseFilter) -> Bool {
        #if os(iOS)
        libraryIsEmpty && scope == .all && whose == .all
        #else
        false
        #endif
    }

    /// The three steps of the first-run home (board P-Home-First).
    private static let firstSteps: [(title: String, detail: String)] = [
        ("Record", "Words appear while people talk."),
        ("Stop", "Transcribe works out who said what."),
        ("Name a voice once", "That person is labelled automatically in every recording after."),
    ]

    /// Board P-Home-First: "Record a conversation. See who said what.", where it works, the three steps on a plain
    /// card, the setup card while the speech models get ready (today's card, with its ids), then "Tap to start your
    /// first recording" over "or import an audio file" and an arrow down to the record key.
    private func firstRun(setupShown: Bool) -> some View {
        let platform = DevicePlatform.current
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Record a conversation.\nSee who said what.")
                    .scaledFont(size: 26, weight: .bold, relativeTo: .title)
                    .tracking(-0.4)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                // The kit's own sentence about where it works (as "No recordings yet" said it).
                Text("Transcribe works on this \(platform.noun), even offline.")
                    .scaledFont(size: 15, relativeTo: .subheadline)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Home.empty)

            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(Self.firstSteps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .top, spacing: 14) {
                        Text(verbatim: "\(i + 1)")
                            .scaledFont(size: 15, weight: .bold, relativeTo: .subheadline)
                            .foregroundStyle(DS.Colour.ink)
                            .frame(width: 30, height: 30)
                            .background { Circle().fill(DS.Colour.neutralFill) }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title)
                                .scaledFont(size: 17, weight: .semibold, relativeTo: .headline)
                                .foregroundStyle(DS.Colour.ink)
                            Text(step.detail)
                                .scaledFont(size: 15, relativeTo: .subheadline)
                                .foregroundStyle(DS.Colour.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Step \(i + 1): \(step.title). \(step.detail)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(radius: 20)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Home.firstSteps)

            if setupShown { ModelsCard() }

            VStack(spacing: 4) {
                Text("Tap to start your first recording")
                    .scaledFont(size: 17, weight: .semibold, relativeTo: .headline)
                    .foregroundStyle(DS.Colour.ink)
                    .multilineTextAlignment(.center)
                Button { isImporterPresented = true } label: {
                    Text("or import an audio file")
                        .scaledFont(size: 15, relativeTo: .subheadline)
                        .foregroundStyle(DS.Colour.accentText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(importer.isImporting)
                .accessibilityIdentifier(AX.Home.firstImport)
                Image(systemName: "arrow.down")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(DS.Colour.record)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 28)
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    // MARK: Building the timeline

    /// The list for the place and Show, made again only when something it is made from changed (`HomeTimelineMemo.Key`;
    /// `HomeTimeline.build` holds what this view worked out on every draw until 2026-12-17).
    private func timeline(place: HomePlace, spaces: [SpaceItem]) -> HomeTimelineContent {
        _ = dayChanges
        let calendar = TimelineModel.calendar()
        let locale = Locale.current
        let now = env.clock.now
        let key = HomeTimelineMemo.Key(saves: librarySaves, recordings: recordings.count, folders: folders.count,
                                       profiles: profiles.count, now: now, calendar: calendar, locale: locale,
                                       scope: place.scope, whose: whose,
                                       sharedRevision: env.sharedWithMe?.revision ?? -1,
                                       sharingRevision: env.sync?.sharing?.revision ?? -1,
                                       dismissals: env.askDismissals.list)
        return memo.content(for: key) {
            let shared = HomeScreen.offersWhose(place.scope) ? (env.sharedWithMe?.sections() ?? []) : []
            let hasCopies = shared.contains { !$0.items.isEmpty }
            // A copy's sender in their linked voice's colour (as the Mac's timeline), else slot 1.
            let senderSlots = hasCopies ? TimelineSenderColours.slots(env: env, profiles: profiles) : [:]
            // Who each own recording is shared with (VoiceOver's ", shared with Sam"); nil without a share transport
            // (`sharing-ui.md` "Markers").
            let shareIndex = env.sync?.sharing?.index()
            let dismissals = env.askDismissals
            return HomeTimeline.build(recordings: recordings, folders: folders, profiles: profiles, scope: place.scope,
                                      whose: whose, spaces: spaces, shared: shared, senderSlots: senderSlots,
                                      isDismissed: { dismissals.isDismissed(recordingID: $0, speaker: $1) },
                                      sharedWith: { SharingAsks.sharedNames(shareIndex, recordingID: $0) },
                                      now: now, calendar: calendar, locale: locale)
        }
    }

    private func section(ofOwner ownerKey: String) -> SharedSection? {
        env.sharedWithMe?.sections().first { $0.ownerKey == ownerKey }
    }

    // MARK: Actions

    private func open(_ opening: Opening) {
        if let onOpen { onOpen(opening); return }
        switch opening {
        case .recording(let id):
            // A recording still being captured opens the recording screen, as the Library's row does.
            if env.recorder.isActive, env.recorder.recordingID == id {
                router.presentRecording()
            } else {
                router.showTranscript(id)
            }
        case .shared(let key):
            env.sharedWithMe?.markSeen(key: key)
            router.path.append(.sharedRecording(key))
        }
    }

    /// Yes names the speaker, No rejects the suggestion; then "Saved as Priya" or "Not Priya". A stale ask (answered
    /// or changed elsewhere) changes nothing and says nothing: the row redraws from the store.
    ///
    /// A Yes that named the voice shows the naming payoff toast in place of "Saved as Priya" where its host is above
    /// (glass build, decision 1: "Priya · 14 turns labelled. Recognised automatically in new recordings."), and ends
    /// the one-time naming prompt on this device.
    private func answer(_ ask: RowAsk, _ answer: RowAsk.Answer) {
        do {
            // The turns Yes labels, counted before the save (every turn of that speaker in the recording).
            let turns = answer == .yes ? labelledTurns(ask) : 0
            let result = try ask.answer(answer, using: env.store)
            if answer == .yes, let result {
                env.settings.namingCoachDone = true
                if let showNamingPayoff {
                    showNamingPayoff(NamingPayoff.saved(name: ask.suggestedName, turns: turns, result: result))
                    return
                }
            }
            if answer == .no || result != nil {
                toast = HomeToastMessage(text: ask.toast(for: answer))
            }
        } catch {
            show(error)
        }
    }

    /// How many turns the ask's speaker has in its recording (what a Yes labels), as the Name sheet counts them.
    private func labelledTurns(_ ask: RowAsk) -> Int {
        guard let recording = recordings.first(where: { $0.id == ask.recordingID }) else { return 0 }
        return (recording.transcript?.turns ?? []).filter { $0.effectiveSpeakerKey == ask.key }.count
    }

    /// Move to Space (the row's menu and the swipe's dialog): by hand, so filing never moves it back.
    private func move(_ id: UUID, to space: UUID?) {
        do { try env.store.moveRecording(id, toSpace: space) } catch { show(error) }
    }

    /// Rename… opens the transcript and turns its title into a field in place, as the Library's Rename… does; a
    /// recording being captured opens the recording screen instead (it has no title to edit).
    private func rename(_ recording: Recording) {
        let id = recording.id
        guard recording.stage != .capturing else { open(.recording(id)); return }
        open(.recording(id))
        Task { @MainActor in
            for attempt in 0..<40 {
                try? await Task.sleep(for: .milliseconds(attempt == 0 ? 450 : 50))
                if TranscriptCommands.requestRename(recordingID: id) { return }
            }
        }
    }

    private var alwaysOnAction: HomeScreen.AlwaysOnAction? {
        HomeScreen.alwaysOnAction(isOn: env.settings.alwaysOn, consentShown: env.settings.alwaysOnConsentShown,
                                  mayChangeSetting: env.alwaysOn.mayChangeSetting,
                                  isUnavailable: env.alwaysOn.status.isUnavailable)
    }

    private func runAlwaysOn(_ action: HomeScreen.AlwaysOnAction?) {
        switch action {
        case .openPanel?: NowCardPresenter.shared.openAlwaysOnPanel()   // `HomeSheets` presents the panel
        case .askConsent?: isShowingAlwaysOnConsent = true
        case .turnOnAndOpenPanel?:
            Task {
                await env.alwaysOn.enable()
                NowCardPresenter.shared.openAlwaysOnPanel()
            }
        case nil: break
        }
    }

    private func show(_ error: Error) {
        alert = HomeAlert(title: "Something went wrong", message: LibraryErrors.message(for: error))
    }
}

// MARK: - Rows

/// The key of the recordings-by-id dictionary: the library's saves and how many recordings there are.
private struct HomeRecordingsKey: Equatable {
    var saves: Int
    var count: Int
}

/// What a row's actions hand back to the screen (`HomeView.rowHandlers`).
private struct HomeRowHandlers {
    let open: (HomeView.Opening) -> Void
    let tags: (UUID) -> Void
    /// Share… with the recording's title.
    let share: (UUID, String) -> Void
    let rename: (Recording) -> Void
    let move: (UUID, UUID?) -> Void
    let askMove: (UUID) -> Void
    let delete: (UUID) -> Void
    let error: (Error) -> Void
    let answer: (RowAsk, RowAsk.Answer) -> Void
    /// Stop Receiving from the sender with this owner key.
    let leave: (String) -> Void
}

/// One row of the list with its actions. Equatable on what it draws (its entry, the recording it reads live, the
/// spaces its menu offers, the selection), never on its handlers, and drawn with `.equatable()`: a draw of the screen
/// (a save, the Now card, a toast) leaves every row whose entry did not change alone, and scrolling makes a row's
/// cell from values worked out once (`HomeTimelineEntry`). What changes live (the status, the unseen dot, progress)
/// the row reads itself, so it still redraws when that changes.
private struct HomeTimelineRowCell: View, Equatable {
    let entry: HomeTimelineEntry
    let recording: Recording?
    let spaces: [SpaceItem]
    let isSelected: Bool
    let handlers: HomeRowHandlers

    @Environment(AppEnvironment.self) private var env

    static func == (a: HomeTimelineRowCell, b: HomeTimelineRowCell) -> Bool {
        a.entry == b.entry && a.recording === b.recording && a.isSelected == b.isSelected && a.spaces == b.spaces
    }

    var body: some View {
        let row = entry.row
        let index = entry.index
        let showsLine = TimelineRail.showsLineByDefault && !entry.isLast
        switch row.item {
        case .own(let r):
            if let recording {
                let id = r.id
                let handlers = handlers
                let actions = HomeRowActions(env: env, recording: recording, index: index, spaces: spaces,
                                             onOpen: { handlers.open(.recording(id)) },
                                             onTags: { handlers.tags(id) },
                                             onShare: { handlers.share(id, recording.displayTitle) },
                                             onRename: { handlers.rename(recording) },
                                             onMove: { handlers.move(id, $0) },
                                             onAskMove: { handlers.askMove(id) },
                                             onDelete: { handlers.delete(id) },
                                             onError: { handlers.error($0) })
                TimelineRowView(row: row, index: index, recording: recording, chip: entry.chip,
                                summary: entry.accessibilitySummary, hasOverview: entry.hasOverview,
                                showsLine: showsLine, isSelected: isSelected,
                                onOpen: { handlers.open(.recording(id)) },
                                onAsk: { handlers.answer($0, $1) },
                                accessibilityActions: actions.accessibilityActions)
                    .modifier(actions)
            }
        case .shared(let item, let senderName):
            let handlers = handlers
            let actions = HomeSharedRowActions(env: env, item: item, senderName: senderName,
                                               onOpen: { handlers.open(.shared(item.key)) },
                                               onLeave: { handlers.leave(item.ownerKey) })
            TimelineRowView(row: row, index: index, recording: nil, summary: entry.accessibilitySummary,
                            hasOverview: entry.hasOverview, showsLine: showsLine, isSelected: isSelected,
                            onOpen: { handlers.open(.shared(item.key)) },
                            accessibilityActions: actions.accessibilityActions)
                .modifier(actions)
        }
    }
}

// MARK: - Sheets, dialogs and alerts

struct HomeTagPicker: Identifiable {
    let mode: TagPicker.Mode
    var id: String {
        switch mode {
        case .apply(let id): "apply-\(id.uuidString)"
        case .applyVoice(let id): "voice-\(id.uuidString)"
        case .manage: "manage"
        }
    }
}

struct HomeAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Home's sheets and dialogs: the tag picker, the share sheet, Delete, the swipe's Move to Space, Stop Receiving, the
/// always-on panel and consent sheet, the file importer and the error alert.
private struct HomeSheets: ViewModifier {
    let env: AppEnvironment
    let router: Router
    let recordings: [Recording]
    @Binding var tagPicker: HomeTagPicker?
    @Binding var shareRequest: ShareRequest?
    @Binding var pendingDelete: UUID?
    @Binding var moving: UUID?
    @Binding var leaving: SharedSection?
    @Binding var alert: HomeAlert?
    @Binding var isShowingAlwaysOnConsent: Bool
    @Binding var isImporterPresented: Bool
    let spaces: [SpaceItem]
    let onImported: (UUID) -> Void

    func body(content: Content) -> some View {
        @Bindable var presenter = NowCardPresenter.shared
        content
            .sheet(item: $tagPicker) { picker in
                if picker.mode == .manage { ManageTagsView() } else { TagPicker(mode: picker.mode) }
            }
            .shareWithSheet($shareRequest)
            .confirmationDialog(env.copy.deleteRecordingTitle,
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible, presenting: pendingDelete) { id in
                Button("Delete", role: .destructive) { delete(id) }
                    .accessibilityIdentifier(AX.Home.deleteConfirm)
                Button("Cancel", role: .cancel) {}
            } message: { id in
                // The people who lose their copy of it (`sharing-ui.md` "Removals that ask").
                Text(env.copy.deleteRecordingMessage + SharingAsks.deleteSuffix(env, recordingIDs: [id]))
            }
            .confirmationDialog(HomeScreen.moveToSpaceTitle,
                                isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }),
                                titleVisibility: .visible, presenting: moving) { id in
                ForEach(spaces) { space in
                    Button(space.name) { move(id, to: space.id) }
                        .accessibilityIdentifier(AX.Home.moveDialogItem(AX.slug(space.name)))
                }
                Button(HomeScreen.noSpaceTitle) { move(id, to: nil) }
                    .accessibilityIdentifier(AX.Home.moveDialogNone)
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(leaving.map { SharingCopy.leaveTitle($0.name) } ?? "",
                                isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                                titleVisibility: .visible, presenting: leaving) { section in
                Button(SharingCopy.stopReceiving, role: .destructive) { leave(section) }
                    .accessibilityIdentifier(AX.Home.leaveConfirm)
                Button("Cancel", role: .cancel) {}
            } message: { section in
                Text(SharingCopy(platform: .current).leaveMessage(section.name))
            }
            // The always-on panel, asked for by the Now card's controls and the ⋯ menu (`NowCardPresenter`). Presented
            // here, outside the List: the card's row gets a new identity when the empty state comes or goes, and a sheet
            // on the card closed whenever a save added the first row (G4 reruns). It closes when always-on turns off.
            .sheet(isPresented: $presenter.alwaysOnPanelOpen) {
                AlwaysOnPanel(onOpen: { router.showTranscript($0, replacingPath: true) })
            }
            .onChange(of: env.settings.alwaysOn) { _, on in
                if !on { presenter.alwaysOnPanelOpen = false }
            }
            .sheet(isPresented: $isShowingAlwaysOnConsent) { AlwaysOnConsentSheet() }
            .alwaysOnToast(isSuppressed: presenter.alwaysOnPanelOpen,
                           onOpen: { router.showTranscript($0, replacingPath: true) })
            .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.audio],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls): if let url = urls.first { runImport(from: url) }
                case .failure(let error):
                    alert = HomeAlert(title: "Couldn't import", message: LibraryErrors.message(for: error))
                }
            }
            .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alert?.message ?? "")
            }
    }

    private func delete(_ id: UUID) {
        pendingDelete = nil
        let fileName = recordings.first { $0.id == id }?.audioFileName
        Task {
            do { try await env.deleteRecording(id, audioFileName: fileName) } catch {
                alert = HomeAlert(title: "Something went wrong", message: LibraryErrors.message(for: error))
            }
        }
    }

    private func move(_ id: UUID, to space: UUID?) {
        moving = nil
        do { try env.store.moveRecording(id, toSpace: space) } catch {
            alert = HomeAlert(title: "Something went wrong", message: LibraryErrors.message(for: error))
        }
    }

    /// Stop Receiving from every zone this owner shares with the account (usually one), as Shared with me does.
    private func leave(_ section: SharedSection) {
        leaving = nil
        guard let shared = env.sharedWithMe else { return }
        Task {
            do {
                var left = false
                for zone in section.zoneNames {
                    if try await shared.leave(ownerKey: section.ownerKey, zoneName: zone) { left = true }
                }
                if left { SharingNavigation.shared.showLeft(section.name) }
            } catch {
                alert = HomeAlert(title: SharingCopy.stopReceiving, message: SharingCopy.couldntLeave)
            }
        }
    }

    private func runImport(from url: URL) {
        Task {
            do {
                let id = try await HomeImport.shared.run(from: url, env: env)
                onImported(id)
            } catch {
                alert = HomeAlert(title: "Couldn't import", message: LibraryErrors.message(for: error))
            }
        }
    }
}

/// Pull down to fetch from iCloud now, only while sync is on (as the Library's).
private struct HomePullToSync: ViewModifier {
    @Environment(AppEnvironment.self) private var env

    func body(content: Content) -> some View {
        if let sync = env.sync, env.settings.syncEnabled, !env.config.uiTesting {
            content.refreshable { await sync.refreshNow() }
        } else {
            content
        }
    }
}

extension View {
    /// A clear, separator-less List row with no insets of its own.
    func homePlainRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
