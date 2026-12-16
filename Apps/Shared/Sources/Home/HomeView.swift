import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// Recordings, the new home (redesign of 2026-12-16; board Main and A2-Mac; `home-timeline.md`): the space switcher
/// with the ⋯ menu, the Now card, and one timeline of the user's recordings and those shared with them, grouped by
/// day, week, month or year. The iPhone shows it in `TabShell`'s first tab, the Mac in `MacHomeView`.
///
/// The rows come from `TimelineModel` over the library (`@Query`) and, under All only, the copies in `Sharing.store`
/// (`SharedWithMeCoordinator.sections()`; read only, nothing is copied). The place (All or a space) is
/// `AppSettings.selectedSpaceID`; Show (Everything, Mine, Shared with me) is kept for the session only.
struct HomeView: View {
    /// What a tap on a row opens.
    enum Opening: Equatable {
        case recording(UUID)
        /// A shared copy, by its `SharedItem.key`.
        case shared(String)
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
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
    @State private var importer = HomeImport.shared
    /// Which parts of the Now card show, so its row is laid out again when they change (`NowCardKindProbe`).
    @State private var nowCardKind = ""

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
        let place = HomeScreen.place(selected: env.settings.selectedSpaceID, spaces: spaces)
        let sections = timeline(place: place, spaces: spaces)
        content(sections: sections, place: place, spaces: spaces)
            .safeAreaInset(edge: .top, spacing: 0) { header(place: place) }
            .modifier(HomeSheets(env: env, router: router, recordings: recordings, tagPicker: $tagPicker,
                                 shareRequest: $shareRequest, pendingDelete: $pendingDelete, moving: $moving,
                                 leaving: $leaving, alert: $alert,
                                 isShowingAlwaysOnConsent: $isShowingAlwaysOnConsent,
                                 isImporterPresented: $isImporterPresented, spaces: spaces,
                                 onImported: { open(.recording($0)) }))
            .modifier(HomeToastHost(message: toast))
            .copyFeedbackToast()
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
            .onChange(of: Self.sendersShown(sections), initial: true) { _, n in SharingTestStates.entrySenders = n }
            .onChange(of: place.scope) { _, scope in
                // Show applies under All only; a space shows its own recordings.
                if !HomeScreen.offersWhose(scope) { whose = .all }
            }
            .screenBackground()
            .navigationTitle("Recordings")
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Home.screen)
    }

    // MARK: Header

    /// The switcher filling the width, then the round ⋯ button (`home-timeline.md` "Recordings tab", 1).
    private func header(place: HomePlace) -> some View {
        HStack(alignment: .center, spacing: 8) {
            SpaceSwitcherView(showsNewButton: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            moreMenu(place: place)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background { DS.Colour.ground.ignoresSafeArea(edges: .top) }
    }

    private func moreMenu(place: HomePlace) -> some View {
        let alwaysOn = alwaysOnAction
        return Menu {
            ForEach(HomeScreen.moreItems(scope: place.scope, alwaysOn: alwaysOn), id: \.self) { item in
                moreItem(item, alwaysOn: alwaysOn)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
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
        case .manageSpaces:
            Button(item.title, systemImage: "square.stack") { router.path.append(.manageSpaces) }
                .accessibilityIdentifier(AX.Home.More.manageSpaces)
        case .manageTags:
            Button(item.title, systemImage: "face.smiling") { tagPicker = HomeTagPicker(mode: .manage) }
                .accessibilityIdentifier(AX.Home.More.manageTags)
        case .groupBy:
            Picker(selection: groupingBinding) {
                ForEach(TimelineGrouping.allCases, id: \.self) { grouping in
                    Text(grouping.title)
                        .tag(grouping)
                        .accessibilityIdentifier(AX.Home.More.groupBy(grouping.rawValue))
                }
            } label: {
                Label(item.title, systemImage: "calendar")
            }
            .pickerStyle(.menu)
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

    private var groupingBinding: Binding<TimelineGrouping> {
        Binding(get: { env.settings.timelineGrouping }, set: { env.settings.timelineGrouping = $0 })
    }

    // MARK: The list

    @ViewBuilder
    private func content(sections: [TimelineSection], place: HomePlace, spaces: [SpaceItem]) -> some View {
        let byID = Dictionary(recordings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let tagsByID = Dictionary(folders.filter { !$0.isSpace }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let offsets = Self.offsets(sections)
        let total = sections.reduce(0) { $0 + $1.count }
        // Who each own recording is shared with (VoiceOver's ", shared with Sam"), read once per redraw; nil without a
        // share transport (`sharing-ui.md` "Markers").
        let shareIndex = env.sync?.sharing?.index()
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
                if recordings.isEmpty, ModelsCard.isShown(env.models) {
                    ModelsCard()
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }
                if sections.isEmpty {
                    emptyState(place: place, setupShown: recordings.isEmpty && ModelsCard.isShown(env.models))
                }
            }
            .frame(maxWidth: .infinity)
            .homePlainRow()
            // A new identity when the card's parts change: the List did not grow the row when the card appeared in it.
            // (The empty state and the setup card share the row, so they join its identity too.)
            .id("now." + nowCardKind + (sections.isEmpty ? ".empty" : "")
                + (recordings.isEmpty && ModelsCard.isShown(env.models) ? ".setup" : ""))
            ForEach(Array(sections.enumerated()), id: \.element.id) { s, section in
                Section {
                    ForEach(Array(section.rows.enumerated()), id: \.element.id) { r, row in
                        let index = offsets[s] + r
                        rowView(row, index: index, isLast: index == total - 1, byID: byID, tagsByID: tagsByID,
                                spaces: spaces, shareIndex: shareIndex)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 5)
                            .homePlainRow()
                    }
                } header: {
                    heading(section, index: s)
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

    /// The first heading carries Group by; the others their count.
    @ViewBuilder private func heading(_ section: TimelineSection, index: Int) -> some View {
        Group {
            if index == 0 {
                SectionHeading(section.heading, style: .timeline, id: AX.Home.section(index)) {
                    CompactSegmentedControl("Group by", options: TimelineGrouping.allCases, selection: groupingBinding,
                                            title: { $0.title }, id: AX.Home.groupBy,
                                            optionID: { AX.Home.groupByOption($0.rawValue) },
                                            valueText: { $0.rawValue })
                }
            } else {
                SectionHeading(section.heading, trailing: "\(section.count)", style: .timeline,
                               id: AX.Home.section(index))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Colour.ground)
        .listRowInsets(EdgeInsets())
    }

    @ViewBuilder
    private func rowView(_ row: TimelineRow, index: Int, isLast: Bool, byID: [UUID: Recording],
                         tagsByID: [UUID: Folder], spaces: [SpaceItem], shareIndex: SharingIndex?) -> some View {
        switch row.item {
        case .own(let r):
            if let recording = byID[r.id] {
                let tags = recording.tags(resolvingIn: tagsByID)
                let chip = tags.first.map { TimelineRowView.Chip(emoji: $0.displayEmoji, title: $0.title) }
                let actions = HomeRowActions(env: env, recording: recording, index: index, spaces: spaces,
                                             onOpen: { open(.recording(r.id)) },
                                             onTags: { tagPicker = HomeTagPicker(mode: .apply(recordingID: r.id)) },
                                             onShare: { shareRequest = ShareRequest(target: .recording(r.id),
                                                                                    title: recording.displayTitle) },
                                             onRename: { rename(recording) },
                                             onMove: { move(r.id, to: $0) },
                                             onAskMove: { moving = r.id },
                                             onDelete: { pendingDelete = r.id },
                                             onError: { show($0) })
                TimelineRowView(row: row, index: index, recording: recording, chip: chip,
                                tagNames: tags.map { $0.title.isEmpty ? $0.displayEmoji : $0.title },
                                sharedWith: SharingAsks.sharedNames(shareIndex, recordingID: r.id),
                                showsLine: TimelineRail.showsLineByDefault && !isLast,
                                isSelected: selectedItemID == row.id,
                                onOpen: { open(.recording(r.id)) },
                                onAsk: { answer($0, $1) },
                                accessibilityActions: actions.accessibilityActions)
                    .modifier(actions)
            }
        case .shared(let item, let senderName):
            let actions = HomeSharedRowActions(env: env, item: item, senderName: senderName,
                                               onOpen: { open(.shared(item.key)) },
                                               onLeave: { leaving = section(ofOwner: item.ownerKey) })
            TimelineRowView(row: row, index: index, recording: nil,
                            showsLine: TimelineRail.showsLineByDefault && !isLast,
                            isSelected: selectedItemID == row.id,
                            onOpen: { open(.shared(item.key)) },
                            accessibilityActions: actions.accessibilityActions)
                .modifier(actions)
        }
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

    // MARK: Building the timeline

    /// The sections for the place and Show, rebuilt from the queries and the shared copies on each change.
    private func timeline(place: HomePlace, spaces: [SpaceItem]) -> [TimelineSection] {
        let names = Dictionary(profiles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let tagsByID = Dictionary(folders.filter { !$0.isSpace }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let own = recordings.compactMap { recording -> TimelineRecording? in
            guard !GoneModels.isGone(recording) else { return nil }
            let ready = recording.stage == .ready
            let overview = ready ? SummaryPreviewCache.shared.overview(for: recording) : nil
            let candidates: [RowAsk.Candidate] = ready ? recording.sortedSpeakers.compactMap { speaker in
                if env.askDismissals.isDismissed(recordingID: recording.id, speaker: speaker.key) { return nil }
                return RowAsk.Candidate(speaker, suggestedName: speaker.suggestedProfileID.flatMap { names[$0] })
            } : []
            return TimelineRecording(recording, overview: overview,
                                     tagIDs: recording.tags(resolvingIn: tagsByID).map(\.id),
                                     askCandidates: candidates)
        }
        let shared = HomeScreen.offersWhose(place.scope)
            ? TimelineModel.sharedItems(env.sharedWithMe?.sections() ?? []) : []
        let items = TimelineModel.items(own: own, shared: shared, scope: place.scope, whose: whose,
                                        spaces: Set(spaces.map(\.id)))
        let spaceNames = Dictionary(spaces.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        // A copy's sender in their linked voice's colour (as the Mac's timeline), else slot 1.
        let senderSlots = shared.isEmpty ? [:] : TimelineSenderColours.slots(env: env, profiles: profiles)
        return TimelineModel.sections(items, grouping: env.settings.timelineGrouping, scope: place.scope,
                                      spaceNames: spaceNames, now: env.clock.now,
                                      calendar: TimelineModel.calendar(), locale: .current,
                                      senderSlots: senderSlots)
    }

    /// How many senders have a copy among the rows.
    private static func sendersShown(_ sections: [TimelineSection]) -> Int {
        var owners: Set<String> = []
        for section in sections {
            for row in section.rows {
                if case .shared(let item, _) = row.item { owners.insert(item.ownerKey) }
            }
        }
        return owners.count
    }

    /// Each section's first row index, so row ids count across sections.
    private static func offsets(_ sections: [TimelineSection]) -> [Int] {
        var result: [Int] = []
        var running = 0
        for section in sections {
            result.append(running)
            running += section.count
        }
        return result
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
    private func answer(_ ask: RowAsk, _ answer: RowAsk.Answer) {
        do {
            let result = try ask.answer(answer, using: env.store)
            if answer == .no || result != nil {
                toast = HomeToastMessage(text: ask.toast(for: answer))
            }
        } catch {
            show(error)
        }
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
            .sheet(item: $tagPicker) { TagPicker(mode: $0.mode) }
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
