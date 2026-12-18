import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// People on the Mac (redesign of 2026-12-16; board P-Mac-People; `people.md` "Mac People"), shown by `MacHomeView`
/// under its header when People is chosen. A left column 384 wide: the space switcher, "Unnamed voices · 3" on a white
/// card, "Voices", "Sharing With" and "Shared With You", then at the bottom whatever the home puts there (the record
/// control and footer) with the Discard toast above it. A right pane (white, radius 18, inset 12): the selected voice's
/// `PersonView`, an unnamed voice's actions (`MacUnnamedVoicePane`), or a person you share with
/// (`SharePersonDetailView`, Settings' page).
///
/// The list: `PeopleListModel` decides it, `MacPeopleModel` narrows it by the header's search text and walks it.
/// Keys while the list has focus: ↑/↓ move, Return names the selected unnamed voice (the Name sheet), ⌫ discards it
/// with Undo. ⌘F is the header's (it owns the search field).
///
/// The selected saved voice is `MacSelection.voice`, so a `.person(id)` push turned into that selection by
/// `MacRootView.absorb` (a transcript's speaker, the Name sheet) shows here. A "Shared With You" row shows that
/// sender's copies alone on Recordings under All, with the sender in the search (`Router.showRecordings(sharedBy:)`).
struct MacPeopleView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var macSelection
    @Environment(\.toastDuration) private var toastDuration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var profiles: [VoiceProfile]
    @Query private var folders: [Folder]
    @Query private var sharePeople: [SharePerson]

    /// The header's search text ("Search People"); empty shows everything.
    private let searchText: String
    /// What the home puts at the foot of the left column (the record control and the privacy footer).
    private let bottom: AnyView?

    @State private var selected: MacPeopleItem?
    @State private var showAllUnnamed = false
    @State private var toast: DiscardToastState?
    @State private var toastGeneration = 0
    @State private var errorText: String?
    @FocusState private var listFocused: Bool

    /// The People section alone (no search text, nothing at the foot of the list).
    init(searchText: String = "") {
        self.searchText = searchText
        self.bottom = nil
    }

    /// The People section with the header's search text and the home's record control under the list.
    init<Bottom: View>(searchText: String = "", @ViewBuilder bottom: () -> Bottom) {
        self.searchText = searchText
        self.bottom = AnyView(bottom())
    }

    /// The toast after a discard and what its Undo puts back.
    private struct DiscardToastState {
        let text: String
        let discarded: DiscardedVoice
        let item: MacPeopleItem
    }

    /// What the list is built from, read once per update from the queries and the coordinators.
    private struct Inputs {
        var unnamed: [PeopleListModel.UnnamedVoice] = []
        var people: [PeopleListModel.Person] = []
        var sharingWith: [PeopleListModel.SharingPerson] = []
        var senders: [PeopleListModel.Sender] = []
        var recordingTitles: [UUID: String] = [:]
        var quotes: [UUID: [String]] = [:]
        /// Voices a person the user shares with is linked to (the row's glyph).
        var sharedVoices: Set<UUID> = []
        var spaces: [SpaceItem] = []
        var spaceID: UUID?
    }

    var body: some View {
        let inputs = readInputs()
        let content = MacPeopleModel.content(unnamed: inputs.unnamed, people: inputs.people, spaceID: inputs.spaceID,
                                             showAllUnnamed: showAllUnnamed, sharingWith: inputs.sharingWith,
                                             sharedWithYou: inputs.senders, query: searchText,
                                             recordingTitles: inputs.recordingTitles, quotes: inputs.quotes)
        // Every row there is under this space, unsearched: a selection outside it is gone (named, discarded,
        // forgotten, no longer shared with).
        let everything = PeopleListModel.content(unnamed: inputs.unnamed, people: inputs.people,
                                                 spaceID: inputs.spaceID, showAllUnnamed: true,
                                                 sharingWith: inputs.sharingWith)
        let allRows = MacPeopleModel.rows(everything)
        let rows = MacPeopleModel.rows(content)

        HStack(spacing: 0) {
            leftColumn(content, inputs: inputs, rows: rows)
                .frame(width: MacPeopleMetrics.columnWidth)
            detailPane(inputs: inputs)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    RoundedRectangle(cornerRadius: MacPeopleMetrics.detailRadius, style: .continuous)
                        .fill(DS.Colour.surface)
                        .shadow(color: DS.Colour.shadow.opacity(0.07), radius: 7, x: 0, y: 2)
                }
                .clipShape(RoundedRectangle(cornerRadius: MacPeopleMetrics.detailRadius, style: .continuous))
                .padding(.top, 12)
                .padding(.trailing, 12)
                .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.People.macScreen)
        .onChange(of: allRows) { _, rows in
            // Only drop what went; a voice from a transcript that this space does not list stays shown.
            if let item = selected, case .person = item { return }
            selected = MacPeopleModel.resolve(selected, in: rows)
        }
        .onChange(of: profiles.map(\.id)) { _, ids in
            if case .person(let id)? = selected, !ids.contains(id) { selected = nil }
        }
        .onChange(of: macSelection.voice, initial: true) { _, id in
            guard let id, selected != .person(id) else { return }
            selected = .person(id)
        }
        .onChange(of: selected) { _, item in
            if case .person(let id)? = item {
                if macSelection.voice != id { macSelection.voice = id }
            } else if macSelection.voice != nil {
                macSelection.voice = nil
            }
        }
        .onChange(of: inputs.spaceID) { _, _ in showAllUnnamed = false }
        .task(id: toastGeneration) {
            guard toastGeneration > 0 else { return }
            let hold = Swift.max(Duration.seconds(MacPeopleModel.undoSeconds), toastDuration)
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy) { toast = nil }
        }
        .alert("Couldn't change this voice", isPresented: Binding(get: { errorText != nil },
                                                                  set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    // MARK: Left column

    private func leftColumn(_ content: PeopleListModel.Content, inputs: Inputs, rows: [MacPeopleItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SpaceSwitcherView()
                .padding(.leading, 16)
                .padding(.trailing, 18)
                .padding(.top, 14)
                .padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // Two saved voices with one name, another device on a different build (moved here from the
                        // old Voices list at the swap, 2026-12-16).
                        if PeopleSyncBanners.shows(profiles: profiles, env: env) {
                            PeopleSyncBanners(profiles: profiles)
                        }
                        list(content, inputs: inputs)
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 12)
                    .padding(.bottom, 16)
                }
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onMoveCommand { direction in move(direction, rows: rows, proxy: proxy) }
                .onDeleteCommand { discardSelected(content, rows: rows) }
                .onKeyPress(.return) { nameSelected(content) ? .handled : .ignored }
                .accessibilityIdentifier(AX.People.macList)
                .safeAreaInset(edge: .bottom, spacing: 0) { foot }
            }
        }
    }

    /// The Discard toast over the home's record control, on a fade into the ground (the board's foot).
    @ViewBuilder private var foot: some View {
        if toast != nil || bottom != nil {
            VStack(spacing: 8) {
                if let toast {
                    MacDiscardToast(text: toast.text) { undo() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let bottom { bottom }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, bottom == nil ? 8 : 40)
            .padding(.bottom, 10)
            .background {
                if bottom != nil {
                    LinearGradient(stops: [.init(color: DS.Colour.ground.opacity(0), location: 0),
                                           .init(color: DS.Colour.ground, location: 0.34)],
                                   startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder
    private func list(_ content: PeopleListModel.Content, inputs: Inputs) -> some View {
        let now = env.clock.now
        VStack(alignment: .leading, spacing: 2) {
            if let heading = content.unnamedHeading {
                VStack(alignment: .leading, spacing: 0) {
                    MacPeopleHeading(title: heading, trailing: nil, id: AX.People.unnamed)
                    ForEach(Array(content.unnamed.enumerated()), id: \.element.id) { i, voice in
                        let item = MacPeopleItem(voice)
                        MacUnnamedRow(voice: voice,
                                      subtitle: MacPeopleModel.unnamedSubtitle(voice, now: now),
                                      index: i,
                                      isSelected: selected == item,
                                      onSelect: { select(item) },
                                      onName: { name(voice) },
                                      onDiscard: { discard(voice, rows: MacPeopleModel.rows(content)) },
                                      onOpenRecording: { openRecording(voice) })
                            .id(item)
                    }
                    if content.showsShowAll {
                        Button(content.showAllTitle) { showAllUnnamed = true }
                            .buttonStyle(.plain)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DS.Colour.accentText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .accessibilityIdentifier(AX.People.unnamedShowAll)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .background {
                    RoundedRectangle(cornerRadius: MacPeopleMetrics.cardRadius, style: .continuous)
                        .fill(DS.Colour.surface)
                        .shadow(color: DS.Colour.shadow.opacity(0.06), radius: 5, x: 0, y: 2)
                }
                .padding(.trailing, 4)
                .accessibilityElement(children: .contain)
            }

            if !content.voices.isEmpty {
                MacPeopleHeading(title: "Voices", trailing: content.voicesCount, id: AX.People.voices)
                ForEach(Array(content.voices.enumerated()), id: \.element.id) { i, person in
                    let item = MacPeopleItem.person(person.id)
                    MacVoiceRow(person: person, index: i, isSelected: selected == item,
                                isSharedWith: inputs.sharedVoices.contains(person.id)) { select(item) }
                        .id(item)
                }
            }

            if !content.sharingWith.isEmpty {
                MacPeopleHeading(title: "Sharing With", trailing: nil, id: AX.People.sharingWithHeading)
                ForEach(Array(content.sharingWith.enumerated()), id: \.element.id) { i, person in
                    let item = MacPeopleItem.sharingWith(person.id)
                    MacPeopleLinkRow(initial: person.initial, title: person.label, subtitle: person.subtitle,
                                     status: person.statusText, isSelected: selected == item,
                                     id: AX.People.sharingWith(i)) { select(item) }
                        .id(item)
                }
            }

            if !content.sharedWithYou.isEmpty {
                MacPeopleHeading(title: "Shared With You", trailing: nil, id: AX.People.sharedWithYouHeading)
                ForEach(Array(content.sharedWithYou.enumerated()), id: \.element.id) { i, sender in
                    MacPeopleLinkRow(initial: sender.initial, title: sender.name, subtitle: sender.subtitle,
                                     status: nil, isSelected: false, id: AX.People.sharedWithYou(i)) {
                        openSender(sender)
                    }
                }
            }

            if content.isEmpty {
                let spaceName = inputs.spaceID.flatMap { id in inputs.spaces.first { $0.id == id }?.name }
                Text(MacPeopleModel.emptyText(spaceName: spaceName, query: searchText))
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.top, 12)
                    .accessibilityIdentifier(AX.People.empty)
                    .staticTextOnMac()
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: content.unnamed.map(\.id))
    }

    // MARK: Right pane

    @ViewBuilder
    private func detailPane(inputs: Inputs) -> some View {
        Group {
            switch selected {
            case .person(let id)?:
                PersonView(profileID: id).id(id)
            case .unnamed(recordingID: let recordingID, key: let key)?:
                if let voice = inputs.unnamed.first(where: { $0.recordingID == recordingID && $0.key == key }) {
                    MacUnnamedVoicePane(voice: voice,
                                        subtitle: MacPeopleModel.unnamedSubtitle(voice, now: env.clock.now),
                                        recordingTitle: inputs.recordingTitles[recordingID],
                                        onName: { name(voice) },
                                        onOpenRecording: { openRecording(voice) },
                                        onDiscard: { discard(voice, rows: MacPeopleModel.rows(
                                            PeopleListModel.content(unnamed: inputs.unnamed, people: inputs.people,
                                                                    spaceID: inputs.spaceID, showAllUnnamed: true))) })
                        .id(voice.id)
                } else {
                    emptyDetail
                }
            case .sharingWith(let id)?:
                // Only while the person is still here: Settings' page calls `dismiss` when its person is gone, which
                // outside a sheet could close the main window.
                if inputs.sharingWith.contains(where: { $0.id == id }),
                   sharePeople.contains(where: { $0.id == id && !GoneModels.isGone($0) }) {
                    SharePersonDetailView(personID: id).id(id)
                } else {
                    emptyDetail
                }
            case nil:
                emptyDetail
            }
        }
        // No container of its own: each page in it is one (`person.screen`, the unnamed pane, the share person's page),
        // and a `.contain` round another as its only child folds the two into the outer id, so `person.screen` never
        // reached the tree (G3b). `AX.People.macDetail` is unused.
    }

    private var emptyDetail: some View {
        Text(MacPeopleModel.selectPrompt)
            .font(.system(size: 13))
            .foregroundStyle(DS.Colour.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier(AX.People.macDetailEmpty)
            .staticTextOnMac()
    }

    // MARK: Actions

    private func select(_ item: MacPeopleItem) {
        selected = item
        listFocused = true
    }

    /// The Name sheet for this voice (`MacRootView` presents `Router.sheet` over the window).
    private func name(_ voice: PeopleListModel.UnnamedVoice) {
        selected = MacPeopleItem(voice)
        router.nameSpeaker(NameSpeakerContext(recordingID: voice.recordingID, key: voice.key))
    }

    /// The recording the voice was heard in: `MacRootView.absorb` selects it (the new home shows it under Recordings).
    private func openRecording(_ voice: PeopleListModel.UnnamedVoice) {
        router.showTranscript(voice.recordingID)
    }

    /// That sender's copies alone: Recordings under All with the sender in the header's search (2026-12-17, Liam;
    /// `Router.showRecordings(sharedBy:)`, which `MacRootView.showOnly` applies), the sender as the selection's sender.
    private func openSender(_ sender: PeopleListModel.Sender) {
        router.showRecordings(sharedBy: sender.ownerKey)
    }

    /// Discards one voice (keeps "Speaker N", learns nothing, never asked about again) and offers Undo. The selection
    /// moves on to the next unnamed voice, so ⌫ can be pressed again.
    private func discard(_ voice: PeopleListModel.UnnamedVoice, rows: [MacPeopleItem]) {
        let item = MacPeopleItem(voice)
        do {
            let discarded = try env.store.discardSpeaker(recordingID: voice.recordingID, key: voice.key)
            if selected == item { selected = MacPeopleModel.selection(after: item, in: rows) }
            env.settings.discardHintSeen = true
            let text = MacPeopleModel.discardToast(voice)
            withAnimation(reduceMotion ? nil : .snappy) {
                toast = DiscardToastState(text: text, discarded: discarded, item: item)
            }
            toastGeneration += 1
            AccessibilityNotification.Announcement(text).post()
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    private func undo() {
        guard let current = toast else { return }
        withAnimation(reduceMotion ? nil : .snappy) { toast = nil }
        do {
            try env.store.undoDiscardSpeaker(current.discarded)
            selected = current.item
        } catch {
            errorText = LibraryErrors.message(for: error)
        }
    }

    private func move(_ direction: MoveCommandDirection, rows: [MacPeopleItem], proxy: ScrollViewProxy) {
        let delta: Int
        switch direction {
        case .up: delta = -1
        case .down: delta = 1
        default: return
        }
        guard let next = MacPeopleModel.step(selected, by: delta, in: rows) else { return }
        selected = next
        proxy.scrollTo(next)
    }

    /// The selected unnamed voice among those shown, if one is selected.
    private func selectedUnnamed(_ content: PeopleListModel.Content) -> PeopleListModel.UnnamedVoice? {
        guard case .unnamed(recordingID: let recordingID, key: let key)? = selected else { return nil }
        return content.unnamed.first { $0.recordingID == recordingID && $0.key == key }
    }

    /// ⌫: discards the selected unnamed voice; nothing for any other row (a saved voice is forgotten only from its
    /// page, after asking).
    private func discardSelected(_ content: PeopleListModel.Content, rows: [MacPeopleItem]) {
        guard let voice = selectedUnnamed(content) else { return }
        discard(voice, rows: rows)
    }

    /// Return: the Name sheet for the selected unnamed voice. False (the key goes on) for any other row.
    private func nameSelected(_ content: PeopleListModel.Content) -> Bool {
        guard let voice = selectedUnnamed(content) else { return false }
        name(voice)
        return true
    }

    // MARK: Reading

    private func readInputs() -> Inputs {
        var inputs = Inputs()
        let liveProfiles = profiles.filter { !GoneModels.isGone($0) }
        let liveRecordings = recordings.filter { !GoneModels.isGone($0) }
        inputs.spaces = Spaces.items(folders.filter { !GoneModels.isGone($0) })
        inputs.spaceID = Spaces.validSelection(env.settings.selectedSpaceID, in: inputs.spaces)
        let spaceIDs = Set(inputs.spaces.map(\.id))
        let names = Dictionary(liveProfiles.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let channel = (env.store as? LibraryStore)?.localChannel ?? CaptureChannel.mac

        inputs.unnamed = PeopleListModel.unnamedVoices(in: liveRecordings, profileNames: names)
        // V12 (`contact-sync.md`): the linked contact's organisation, read from Contacts now, as on the iPhone; reading
        // `revision` draws the list again when Contacts or a link changes.
        _ = env.contacts?.revision
        inputs.people = liveProfiles.map { profile in
            var person = PeopleListModel.person(profile, spaceIDs: spaceIDs, localChannel: channel)
            person.company = env.contacts?.card(for: profile)?.company
            return person
        }
        for p in liveProfiles {
            let quotes = p.samples.compactMap(\.quote)
            if !quotes.isEmpty { inputs.quotes[p.id] = quotes }
        }
        for r in liveRecordings { inputs.recordingTitles[r.id] = r.displayTitle }

        let liveSharePeople = sharePeople.filter { !GoneModels.isGone($0) }
        inputs.sharedVoices = Set(liveSharePeople.compactMap(\.linkedVoiceProfileID))
        inputs.sharingWith = sharingWith(liveSharePeople)
        inputs.senders = env.sharedWithMe?.sections().map(PeopleListModel.Sender.init) ?? []
        return inputs
    }

    /// The people the user shares with, as Settings → Sharing lists them: from the owner's coordinator when sync is
    /// set up (its index is cached, and it knows where each share stands), else straight from the library (no status).
    private func sharingWith(_ stored: [SharePerson]) -> [PeopleListModel.SharingPerson] {
        guard !stored.isEmpty else { return [] }
        let owner = env.sync?.sharing
        let summaries: [SharePersonSummary]
        if let owner {
            summaries = owner.index()?.personSummaries() ?? []
        } else if let store = env.store as? LibraryStore {
            summaries = (try? SharingIndex.read(store))?.personSummaries() ?? []
        } else {
            summaries = []
        }
        let byID = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return summaries.map { summary in
            PeopleListModel.sharingPerson(summary, person: byID[summary.id],
                                          status: owner?.personStatus(personID: summary.id))
        }
    }
}
