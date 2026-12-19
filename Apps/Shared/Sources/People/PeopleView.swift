import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// People (redesign of 2026-12-16; board P-iPhone-People; `people.md` "People"): the space switcher, the unnamed voices
/// of recent recordings (name or discard each), the saved voices, and who the user shares with and who shares with
/// them. `PeopleListModel` decides the lists; `PeopleScreen` the words.
///
/// A grouped `List` (inset grouped on the iPhone), so an unnamed row's swipe-left Discard is the system's, clipped to
/// the card as the board draws it. The Mac shows Discard on the row instead (2.13 may wrap this or draw its own list).
///
/// Glass build of 2026-12-19 (board P-People; `iphone-glass.md` "People"): a plain "People" title until a space
/// exists (then the switcher); Everyone | Sharing With | Shared With You while there is any sharing; the unnamed
/// voices under "Needs a name · 2", each with a play button for a clip of the voice and its dashed chip; the discard
/// hint with a ✕ that hides it for good; the saved people under "People" ("4 people"), without the bars.
struct PeopleView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Query private var profiles: [VoiceProfile]
    @Query private var recordings: [Recording]
    @Query private var folders: [Folder]

    /// "Show all 12" pressed (not remembered).
    @State private var showAllUnnamed = false
    /// Everyone, Sharing With or Shared With You (kept for the session).
    @State private var filter: PeopleFilter = .everyone
    @State private var undo: PeopleDiscardUndo?
    @State private var errorText: String?
    /// Saves of the library's context while People is made (`onLibrarySave`): the key of `library`.
    @State private var saves = 0
    /// What People reads from the library (performance, 2026-12-17): made again after a save, a change of spaces or of
    /// Contacts, not on every draw (`PeopleLibrary`).
    @State private var library = LibraryViewCache<PeopleLibrary.Key, PeopleLibrary>()

    private static let disc: CGFloat = 40

    init() {
        // Every recording's speakers in the same fetch: People reads them all for its unnamed voices and counts, and
        // a speaker list faulted in one recording at a time was a store read per recording (performance, 2026-12-17).
        var recordingsFetch = FetchDescriptor<Recording>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        recordingsFetch.relationshipKeyPathsForPrefetching = [\.speakers]
        _recordings = Query(recordingsFetch)
        // Each voice's samples (its "needs a sample here" and its bars) in the same fetch too.
        var profilesFetch = FetchDescriptor<VoiceProfile>()
        profilesFetch.relationshipKeyPathsForPrefetching = [\.samples]
        _profiles = Query(profilesFetch)
    }

    var body: some View {
        let spaces = Spaces.items(folders)
        let key = PeopleLibrary.Key(saves: saves, recordings: recordings.count, profiles: profiles.count,
                                    spaceIDs: spaces.map(\.id), contacts: env.contacts?.revision ?? 0)
        let lib = library.value(for: key) {
            PeopleLibrary(env: env, profiles: profiles, recordings: recordings, spaceIDs: Set(spaces.map(\.id)))
        }
        let data = PeopleData(env: env, library: lib, spaces: spaces, showAllUnnamed: showAllUnnamed)
        VStack(spacing: 0) {
            if spaces.isEmpty {
                // No space yet: the screen's own title (the switcher would hold only "All").
                Text("People")
                    .scaledFont(size: 34, weight: .bold, relativeTo: .largeTitle)
                    .tracking(-0.4)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(AX.People.title)
            } else {
                SpaceSwitcherView()
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }
            if PeopleFilter.isOffered(data.content) {
                PeopleFilterControl(selection: $filter)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 4)
            }
            list(data)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .screenBackground()
        // The title is the back button's name on a person's page; the switcher is the title here.
        .navigationTitle("People")
        .modifier(HiddenNavigationBar())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.People.screen)
        .onLibrarySave(env.store.context) { saves += 1 }
        .discardVoiceToast($undo, store: env.store, onError: { errorText = $0 })
        .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
    }

    // MARK: The list

    private func list(_ data: PeopleData) -> some View {
        let content = data.content
        let shown = filter.resolved(for: content)
        return List {
            // Two saved voices with one name, another device on a different build (moved here from the old Voices
            // list at the swap, 2026-12-16).
            if PeopleSyncBanners.shows(profiles: profiles, env: env) {
                Section {
                    PeopleSyncBanners(profiles: profiles)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
            }
            if shown.showsUnnamed, content.unnamedHeading != nil {
                unnamedSection(content)
            }
            if let text = shown.emptyText(content) {
                Section {
                    Text(text)
                        .font(DS.Typo.listBody)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                        .accessibilityIdentifier(AX.People.filterEmpty)
                }
            }
            if content.isEmpty {
                Section {
                    Text(PeopleScreen.emptyText(spaceName: data.spaceName))
                        .font(DS.Typo.listBody)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                        .accessibilityIdentifier(AX.People.emptyState)
                }
            }
            if shown.showsPeople, !content.voices.isEmpty {
                Section {
                    ForEach(Array(content.voices.enumerated()), id: \.element.id) { i, person in
                        voiceRow(person, index: i, data: data)
                            .modifier(PeopleRowStyle())
                    }
                } header: {
                    SectionHeading("People", trailing: PeopleFilter.peopleCount(content.voices.count), style: .list,
                                   id: AX.People.voices)
                        .modifier(PeopleHeaderStyle())
                }
            }
            if shown.showsSharingWith, !content.sharingWith.isEmpty {
                Section {
                    ForEach(Array(content.sharingWith.enumerated()), id: \.element.id) { i, person in
                        sharingRow(person, index: i)
                            .modifier(PeopleRowStyle())
                    }
                } header: {
                    SectionHeading("Sharing with", style: .list, id: AX.People.sharingWithHeading)
                        .modifier(PeopleHeaderStyle())
                }
            }
            if shown.showsSharedWithYou, !content.sharedWithYou.isEmpty {
                Section {
                    ForEach(Array(content.sharedWithYou.enumerated()), id: \.element.id) { i, sender in
                        senderRow(sender, index: i)
                            .modifier(PeopleRowStyle())
                    }
                } header: {
                    SectionHeading("Shared with you", style: .list, id: AX.People.sharedWithYouHeading)
                        .modifier(PeopleHeaderStyle())
                }
            }
            Section {
                EmptyView()
            } footer: {
                footer
            }
        }
        .modifier(PeopleListStyle())
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 52)
        .animation(reduceMotion ? nil : .snappy, value: env.settings.peopleUnnamedCollapsed)
    }

    // MARK: Unnamed voices

    @ViewBuilder private func unnamedSection(_ content: PeopleListModel.Content) -> some View {
        let settings = env.settings
        let expanded = !settings.peopleUnnamedCollapsed
        let heading = PeopleFilter.needsNameHeading(content.unnamedTotal)
        Section {
            Button {
                settings.peopleUnnamedCollapsed.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text(heading)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.Colour.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colour.chevron)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(heading)
            .accessibilityValue(expanded ? "expanded" : "collapsed")
            .accessibilityHint(expanded ? "Hides the unnamed voices" : "Shows the unnamed voices")
            .accessibilityAddTraits([.isButton, .isHeader])
            .accessibilityIdentifier(AX.People.unnamed)
            .modifier(PeopleRowStyle())

            if expanded {
                ForEach(Array(content.unnamed.enumerated()), id: \.element.id) { i, voice in
                    unnamedRow(voice, index: i)
                        .modifier(PeopleRowStyle())
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { discard(voice) } label: {
                                Label(PeopleScreen.discard, systemImage: "trash")
                            }
                            .accessibilityLabel(PeopleScreen.discardLabel)
                            .accessibilityIdentifier(AX.People.unnamedRowDiscard(i))
                        }
                }
                if content.showsShowAll {
                    Button { showAllUnnamed = true } label: {
                        Text(content.showAllTitle)
                            .font(DS.Typo.listTitle)
                            .foregroundStyle(DS.Colour.accentText)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.People.unnamedShowAll)
                    .modifier(PeopleRowStyle())
                }
            }
        } footer: {
            if !env.settings.discardHintSeen {
                // The hint, with a ✕ that hides it for good (as the first discard does).
                HStack(alignment: .top, spacing: 8) {
                    ListFootnote(PeopleScreen.discardHint(platform: .current, ordinal: content.unnamed.first?.ordinal),
                                 id: AX.People.discardHint)
                    Button { env.settings.discardHintSeen = true } label: {
                        // On the hint's first line and the headings' trailing edge, in a full touch target.
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DS.Colour.secondary)
                            .padding(.top, 4)
                            .padding(.trailing, 4)
                            .frame(width: DS.Space.hit, height: DS.Space.hit, alignment: .topTrailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide this tip")
                    .accessibilityIdentifier(AX.People.discardHintDismiss)
                }
                .textCase(nil)
                .padding(.top, 6)
                .modifier(PeopleFooterStyle())
            }
        }
    }

    private func unnamedRow(_ voice: PeopleListModel.UnnamedVoice, index i: Int) -> some View {
        let now = env.clock.now
        let subtitle = PeopleScreen.unnamedSubtitle(recordedAt: voice.recordedAt, duration: voice.recordingDuration,
                                                    now: now)
        let spoken = PeopleScreen.unnamedSpokenSubtitle(recordedAt: voice.recordedAt,
                                                        duration: voice.recordingDuration, now: now)
        return HStack(spacing: 12) {
            unnamedPlayButton(voice, index: i)
            Button { router.showTranscript(voice.recordingID) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        // The dashed chip in the voice's colour ("Priya?", "Speaker 3"), as the transcript draws it.
                        SpeakerChip(name: voice.suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? "Speaker \(voice.ordinal)",
                                    slot: voice.slot,
                                    style: (voice.suggestedName ?? "").isEmpty ? .unnamed : .suggested,
                                    size: .compact)
                        Text(subtitle)
                            .font(DS.Typo.meta)
                            .foregroundStyle(DS.Colour.secondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(voice.title), \(spoken)")
            .accessibilityHint("Opens the transcript")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: PeopleScreen.discardLabel) { discard(voice) }
            .accessibilityIdentifier(AX.People.unnamedRow(i))

            Button {
                router.nameSpeaker(NameSpeakerContext(recordingID: voice.recordingID, key: voice.key))
            } label: {
                Text("Name")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colour.accentText)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Capsule().fill(DS.Colour.accentFill))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Name \(voice.title)")
            .accessibilityIdentifier(AX.People.unnamedRowName(i))

            #if os(macOS)
            Button(PeopleScreen.discard) { discard(voice) }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.destructive)
                .accessibilityLabel(PeopleScreen.discardLabel)
                .accessibilityIdentifier(AX.People.unnamedRowDiscard(i))
            #endif
        }
    }

    /// Plays (or pauses) a clip of the unnamed voice from its recording: the clip the Name sheet's Listen plays first.
    /// Disabled while the recording's audio is not on this device.
    private func unnamedPlayButton(_ voice: PeopleListModel.UnnamedVoice, index i: Int) -> some View {
        let recording = recordings.first { $0.id == voice.recordingID }
        let isPlaying = UnnamedVoiceClip.isPlaying(voice, env: env)
        let canPlay = UnnamedVoiceClip.canPlay(recording, env: env)
        return Button {
            UnnamedVoiceClip.toggle(voice, recording: recording, env: env)
        } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(canPlay ? DS.Colour.accentText : DS.Colour.tertiary)
                .frame(width: Self.disc, height: Self.disc)
                .background { Circle().fill(canPlay ? DS.Colour.accentFill : DS.Colour.neutralFill) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canPlay)
        .accessibilityLabel(isPlaying ? "Pause this voice" : "Play this voice")
        .accessibilityIdentifier(AX.People.unnamedRowPlay(i))
    }

    private func discard(_ voice: PeopleListModel.UnnamedVoice) {
        do {
            let discarded = try env.store.discardSpeaker(recordingID: voice.recordingID, key: voice.key)
            if !env.settings.discardHintSeen { env.settings.discardHintSeen = true }
            undo = PeopleDiscardUndo(voice: discarded, ordinal: voice.ordinal)
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    // MARK: Voices

    private func voiceRow(_ person: PeopleListModel.Person, index i: Int, data: PeopleData) -> some View {
        let subtitle = person.subtitle(platform: .current)
        let sharesWith = data.linkedVoiceIDs.contains(person.id)
        return Button { router.path.append(.person(person.id)) } label: {
            HStack(spacing: 12) {
                PersonDisc(initial: person.initial, slot: person.slot, diameter: Self.disc)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(person.name)
                            .font(DS.Typo.listTitle.weight(.medium))
                            .foregroundStyle(DS.Colour.ink)
                            .lineLimit(1)
                        if person.isMe {
                            Text("You")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(DS.Colour.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.neutralFill))
                        }
                        if sharesWith {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(DS.Colour.secondary)
                        }
                    }
                    Text(subtitle)
                        .font(DS.Typo.meta)
                        .foregroundStyle(person.isWarning ? DS.Colour.warningText : DS.Colour.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PeopleScreen.voiceLabel(name: person.name, isMe: person.isMe, sharesWith: sharesWith,
                                                    subtitle: subtitle))
        .accessibilityValue(person.name)
        .accessibilityHint("Opens their page")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AX.People.voice(i))
    }

    // MARK: Sharing

    private func sharingRow(_ person: PeopleListModel.SharingPerson, index i: Int) -> some View {
        Button { router.path.append(.sharePerson(person.id)) } label: {
            HStack(spacing: 12) {
                PersonDisc(initial: person.initial, slot: nil, diameter: Self.disc)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.label)
                        .font(DS.Typo.listTitle.weight(.medium))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    Text(person.subtitle)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let status = person.statusText {
                    Text(status)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([person.label, person.subtitle, person.statusText].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(person.label)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AX.People.sharingWith(i))
    }

    private func senderRow(_ sender: PeopleListModel.Sender, index i: Int) -> some View {
        // Search with this sender alone: their copies, nothing else (2026-12-17, Liam; `search-tab.md` "Shared by one
        // sender"). The swap removed Shared with me's own screen.
        Button { router.showRecordings(sharedBy: sender.ownerKey) } label: {
            HStack(spacing: 12) {
                PersonDisc(initial: sender.initial, slot: senderSlot(sender), diameter: Self.disc)
                VStack(alignment: .leading, spacing: 1) {
                    Text(sender.name)
                        .font(DS.Typo.listTitle.weight(.medium))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    Text(sender.subtitle)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sender.name), \(sender.subtitle)")
        .accessibilityValue(sender.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AX.People.sharedWithYou(i))
    }

    /// A sender is drawn in the colour of the saved voice with their name, if there is one ("Sam"), else grey.
    private func senderSlot(_ sender: PeopleListModel.Sender) -> Int? {
        profiles.first { $0.name.caseInsensitiveCompare(sender.name) == .orderedSame }
            .map { SpeakerSlots.wrapped($0.colourSlot) }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            ListFootnote(env.copy.voicesFooter, id: AX.People.footer)
            Button(PeopleScreen.speakerSettings) { router.path.append(.settingsPage(.recording)) }
                .buttonStyle(.plain)
                .font(DS.Typo.meta.weight(.semibold))
                .foregroundStyle(DS.Colour.accentText)
                .padding(.horizontal, 4)
                .frame(minHeight: DS.Space.hit, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityIdentifier(AX.People.speakerSettings)
        }
        .padding(.bottom, 24)
        .modifier(PeopleFooterStyle())
    }
}

/// What People reads from the library, made once per key (performance, 2026-12-17; `redesign-status.md`): the unnamed
/// voices of every finished recording, each saved voice as listed (with its recordings counted in one pass) and its
/// bars. Until then all of it was worked out on every draw of People, which came with every save, sync revision,
/// setting and toast, and touched every speaker of every recording and every voice's samples.
@MainActor
private struct PeopleLibrary {
    /// What it is made from: the library's saves while People is up (and the queries' counts, so a query that refreshes
    /// after the save is read again), the spaces there are, and Contacts (a linked contact's company).
    struct Key: Equatable {
        var saves: Int
        var recordings: Int
        var profiles: Int
        var spaceIDs: [UUID]
        var contacts: Int
    }

    let unnamed: [PeopleListModel.UnnamedVoice]
    let people: [PeopleListModel.Person]

    init(env: AppEnvironment, profiles: [VoiceProfile], recordings: [Recording], spaceIDs: Set<UUID>) {
        let live = profiles.filter { !GoneModels.isGone($0) }
        let localChannel = env.config.channel ?? CaptureChannel.current
        let names = Dictionary(live.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        unnamed = PeopleListModel.unnamedVoices(in: recordings, profileNames: names)
        let counts = PeopleListModel.recordingCounts(in: recordings)
        people = live.map { profile -> PeopleListModel.Person in
            var person = PeopleListModel.person(profile, spaceIDs: spaceIDs, localChannel: localChannel,
                                                recordingCount: counts[profile.id] ?? 0)
            // Release 2: the linked contact's organisation, read from Contacts now ("Northside Build · In 12 recordings").
            person.company = env.contacts?.card(for: profile)?.company
            return person
        }
    }
}

/// What People shows for one draw: the library's part (`PeopleLibrary`, kept between draws) with the space, Show all
/// and the sharing lists, which are read from the sharing coordinators on each draw (they keep their own caches).
@MainActor
private struct PeopleData {
    let content: PeopleListModel.Content
    let spaceName: String?
    /// Voices someone the user shares with is linked to (the board's people glyph after "Sam").
    let linkedVoiceIDs: Set<UUID>

    init(env: AppEnvironment, library: PeopleLibrary, spaces: [SpaceItem], showAllUnnamed: Bool) {
        let spaceID = Spaces.validSelection(env.settings.selectedSpaceID, in: spaces)
        spaceName = spaces.first { $0.id == spaceID }?.name

        var sharing: [PeopleListModel.SharingPerson] = []
        var linked = Set<UUID>()
        if let owner = env.sync?.sharing {
            let stored = owner.people()
            for person in stored { if let id = person.linkedVoiceProfileID { linked.insert(id) } }
            let byID = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for summary in owner.index()?.personSummaries() ?? [] {
                sharing.append(PeopleListModel.sharingPerson(summary, person: byID[summary.id],
                                                             status: owner.personStatus(personID: summary.id)))
            }
        }
        linkedVoiceIDs = linked
        let senders = (env.sharedWithMe?.sections() ?? []).map(PeopleListModel.Sender.init)

        content = PeopleListModel.content(unnamed: library.unnamed, people: library.people, spaceID: spaceID,
                                          showAllUnnamed: showAllUnnamed, sharingWith: sharing,
                                          sharedWithYou: senders)
    }
}

/// A row in People's cards: the card's surface, the board's insets (16 leading, 14 trailing), and dividers that run
/// the row's whole width.
private struct PeopleRowStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowBackground(DS.Colour.surface)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 14))
            .listRowSeparatorTint(DS.Colour.divider)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

/// A section heading over a card: no system insets or upper-casing (the heading pads itself 4 pt, as the board).
private struct PeopleHeaderStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
    }
}

/// A footnote under a card: on the headings' text edge (the footnote pads itself 4 pt, as a heading does), not the
/// system's deeper footer inset, which put it 16 pt to the right of the headings.
private struct PeopleFooterStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
    }
}

/// Inset grouped cards 10 pt apart on the iPhone; the Mac's plain inset list.
private struct PeopleListStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .listStyle(.insetGrouped)
            .listSectionSpacing(10)
            // The first card sits as far under the filter (or the title) as the filter sits under the title, not
            // under the grouped list's own 35 pt top margin.
            .contentMargins(.top, 8, for: .scrollContent)
        #else
        content
            .listStyle(.inset)
        #endif
    }
}

/// The iPhone's People tab has no bar of its own: the space switcher is its title. A pushed page shows its bar.
private struct HiddenNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbarVisibility(.hidden, for: .navigationBar)
        #else
        content
        #endif
    }
}
