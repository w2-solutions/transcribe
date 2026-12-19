import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A person's page (redesign of 2026-12-16; boards P-iPhone-Person and P-Mac-People's right pane; `people.md` "A
/// person"): the colour disc, the name (Edit makes it a field, with "This is me"), the status line, the spaces the
/// voice is in, auto-labelling, the samples by sound group, the recordings they appear in, Merge and Forget. Reached
/// through `Route.person(_:)`; the Mac's People section shows it in its detail pane, so it lays out on both.
///
/// Every change goes through the store calls the old Voice profile used (`VoiceDetailView`, deleted at the swap of
/// 2026-12-16): nothing about matching
/// changes. A voice's tags (V11) are never shown here (`people.md` decision 9); only its spaces.
///
/// Glass build of 2026-12-19 (boards P-Person, P-Person-Advanced and M-People's right pane; `iphone-glass.md` "A
/// person"): under the header and the spaces, three tiles (recordings, talk time summed from the person's speakers'
/// `totalSeconds`, last heard), the recordings ("Recent recordings"), "Said recently" (the newest stored sample quotes,
/// each playing its clip), the contact and sharing cards, and last "Advanced: how Transcribe knows this voice", a
/// disclosure closed by default (open by itself while the voice needs a new sample here) that holds auto-label, the
/// samples, Merge and Forget exactly as they were.
struct PersonView: View {
    let profileID: UUID

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Query private var matches: [VoiceProfile]
    @Query private var allProfiles: [VoiceProfile]
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @Query private var folders: [Folder]

    // Editing the name (the Edit button turns into Done).
    @State private var isEditing = false
    @State private var draftName = ""
    @State private var draftIsMe = false
    @FocusState private var nameFocused: Bool

    @State private var showsColours = false
    @State private var sheet: PersonSheet?
    @State private var confirmForget = false
    @State private var pendingRemoval: UUID?
    @State private var labelEditor: GroupLabelEditor?
    /// iPhone: the expanded sample groups (`PersonSamples.items`; empty means the first only).
    @State private var expandedGroups: Set<String> = []
    /// "Advanced" opened or closed by hand; nil follows the default (closed, open while a new sample is needed here).
    @State private var advancedChosen: Bool?
    @State private var newSpaceShown = false
    @State private var newSpaceName = ""
    @State private var toastText: String?
    @State private var errorText: String?
    /// Release 2 (iPhone): Edit's "Link a Contact…" (`contact-sharing.md`).
    @State private var contactRequest: ContactPickRequest?
    /// Release 2: Invite for this person's contact (`InviteContactView` as a sheet), from the Sharing card's action.
    @State private var inviting: InviteContactRequest?
    /// Saves of the library's context while the page is made (`onLibrarySave`): part of `pageData`'s key.
    @State private var saves = 0
    /// The sound groups and the recordings the voice appears in (performance, 2026-12-17): made again after a save
    /// (or an audio change, while a sample's audio is not here), not on every draw (`PersonPageData`).
    @State private var pageData = LibraryViewCache<PersonPageData.Key, PersonPageData>()

    init(profileID: UUID) {
        self.profileID = profileID
        _matches = Query(filter: #Predicate<VoiceProfile> { $0.id == profileID })
    }

    private var platform: DevicePlatform { .current }

    /// How far a small control's touch area reaches past its drawing, so it is the platform's least target
    /// (`DS.Space.hit`: 44 pt on the iPhone, 32 on the Mac) without moving the layout, as the kit's small controls do.
    private static func hitOutset(_ drawn: CGFloat) -> CGFloat { Swift.max(0, (DS.Space.hit - drawn) / 2) }
    private var localChannel: String { env.config.channel ?? CaptureChannel.current }

    var body: some View {
        Group {
            if let profile = matches.first, !GoneModels.isGone(profile) {
                content(profile)
            } else {
                // Forgotten or merged away while on screen (here or by sync); the router pops us (`GoneModelObserver`).
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        #if os(macOS)
        // The pane's own white surface shows (`MacPeopleView`, `paneSurface`).
        .scrollContentBackground(.hidden)
        #else
        .screenBackground()
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Person.screen)
        .inlineNavigationTitle()
        .toolbar {
            if let profile = matches.first, !GoneModels.isGone(profile) {
                ToolbarItem(placement: .trailingBar) {
                    Button(isEditing ? "Done" : "Edit") {
                        if isEditing { finishEditing(profile) } else { startEditing(profile) }
                    }
                    .fontWeight(isEditing ? .semibold : .regular)
                    .disabled(isEditing && !canFinish(profile))
                    .accessibilityLabel(isEditing ? "Done" : "Edit \(profile.name)")
                    .accessibilityIdentifier(AX.Person.edit)
                }
                if isEditing {
                    ToolbarItem(placement: .leadingBar) {
                        Button("Cancel", role: .cancel) { isEditing = false }
                            .accessibilityIdentifier(AX.Person.editCancel)
                    }
                }
            }
        }
        #if os(iOS)
        .navigationBarBackButtonHidden(isEditing)
        #endif
        .toast(toastText, id: AX.Person.toast)
        .contactPicker($contactRequest) { card in linkContact(card) }
        .inviteContactSheet($inviting) { toast in showToast(toast) }
        .sheet(item: $sheet) { sheet in sheetView(sheet) }
        .alert("Something went wrong", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .alert("New Space", isPresented: $newSpaceShown) {
            TextField("Name", text: $newSpaceName)
                .inputCapitalization(.words)
            Button("Create") { createSpaceAndAdd() }
            Button("Cancel", role: .cancel) { newSpaceName = "" }
        } message: {
            Text("The new space holds this person. Their future recordings can be filed there.")
        }
        .onDisappear {
            if let id = env.player.playingClipID, isSampleClip(id) || isSaidClip(id) { env.player.stop() }
        }
        .onLibrarySave(env.store.context) { saves += 1 }
    }

    /// The page's sound groups and appearances, kept while their key holds. The audio part of the key is read only
    /// while a sample's audio is not on this device (the last value says), so audio sync's revisions redraw nothing
    /// else.
    private func data(_ profile: VoiceProfile) -> PersonPageData {
        var audio: PersonPageData.AudioKey?
        if pageData.current?.watchesAudio ?? true, let sync = env.sync {
            audio = PersonPageData.AudioKey(revision: sync.audio?.revision ?? 0, syncEnabled: env.settings.syncEnabled,
                                            syncAudio: env.settings.syncAudio, status: sync.status)
        }
        let key = PersonPageData.Key(profileID: profile.id, saves: saves, recordings: recordings.count,
                                     channel: localChannel, audio: audio)
        return pageData.value(for: key) {
            PersonPageData(profile: profile, recordings: recordings, localChannel: localChannel, env: env)
        }
    }

    // MARK: Content

    private func content(_ profile: VoiceProfile) -> some View {
        let page = data(profile)
        // Release 2: the linked contact, read from Contacts now (nil with no link, no access, or a deleted contact).
        let card = env.contacts?.card(for: profile)
        let contact = card.map { PersonContactSection.make(card: $0, voiceName: profile.name) }
        let sharing = sharingSection(profile)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(profile, contact: contact)
                spacesBlock(profile)
                if !page.appearances.isEmpty {
                    tilesBlock(page)
                }
                appearsInBlock(page.appearances)
                if !page.said.isEmpty {
                    saidRecentlyBlock(page, slot: profile.colourSlot)
                }
                if let contact {
                    PersonContactCard(section: contact, canEditInContacts: ContactPresenter.canShow(env.contacts?.access),
                                      onEditInContacts: { editInContacts(profile) })
                }
                if isEditing, env.contacts != nil {
                    PersonContactEditActions(isLinked: contact != nil, useAsName: contact?.useAsName,
                                             onLink: { contactRequest = ContactPickRequest(query: profile.name) },
                                             onUseName: { draftName = $0 },
                                             onUnlink: { unlinkContact(profile) })
                }
                if let sharing {
                    PersonSharingCard(section: sharing) { sharingAction(sharing) }
                }
                // The voice's own settings (the "Voice" group of a linked person's page until the glass build).
                advancedHeader(profile, page: page)
                if isAdvancedOpen(profile) {
                    autoLabelCard(profile)
                    samplesBlock(profile, model: page.samples)
                    actionsBlock(profile)
                }
            }
            // The Mac's pane: the board's inset on every side (M-People, M-Person), the same as an unnamed voice's
            // pane (`MacUnnamedVoicePane`), so the header does not jump between the two. The header adds 4 at the top.
            #if os(macOS)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            #else
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.top, 8)
            #endif
            .padding(.bottom, 32)
            // The Mac's page fills its pane, whose width the user sets with the divider, as the transcript does.
            #if os(macOS)
            .frame(maxWidth: .infinity, alignment: .leading)
            #else
            .frame(maxWidth: 680, alignment: .leading)
            #endif
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Header

    private func header(_ profile: VoiceProfile, contact: PersonContactSection?) -> some View {
        // Release 2: a linked contact's full name is the title ("Karan Mehta"); the voice keeps its own name ("Karan")
        // in transcripts.
        let title = contact?.title ?? profile.name
        return HStack(alignment: .center, spacing: 16) {
            colourButton(profile)
            VStack(alignment: .leading, spacing: 6) {
                if isEditing {
                    nameEditor(profile)
                } else {
                    Text(title)
                        .font(DS.Typo.screenTitle)
                        .tracking(-0.4)
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityValue(title)
                        .accessibilityIdentifier(AX.Person.name)
                    if let detail = contact?.subtitle {
                        Text(detail)
                            .font(DS.Typo.listBody)
                            .foregroundStyle(DS.Colour.secondary)
                            .lineLimit(2)
                            .accessibilityValue(detail)
                            .accessibilityIdentifier(AX.Person.contactDetail)
                    }
                    statusLine(profile)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    /// The 64 pt disc in the person's colour, ringed, with a palette badge: it opens the colour picker.
    private func colourButton(_ profile: VoiceProfile) -> some View {
        let colour = SpeakerPalette.colour(slot: profile.colourSlot)
        return Button { showsColours = true } label: {
            ZStack(alignment: .bottomTrailing) {
                PersonDisc(initial: profile.initial, slot: profile.colourSlot, diameter: 64)
                    .padding(4)
                    .overlay { Circle().strokeBorder(colour.dot, lineWidth: 3) }
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .frame(width: 24, height: 24)
                    .background { Circle().fill(DS.Colour.surface) }
                    .overlay { Circle().strokeBorder(DS.Colour.divider, lineWidth: 1) }
                    .accessibilityHidden(true)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Colour")
        .accessibilityValue(SpeakerPalette.name(slot: profile.colourSlot))
        .accessibilityIdentifier(AX.Person.colour)
        .popover(isPresented: $showsColours) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Colour")
                    .font(DS.Typo.chip)
                    .foregroundStyle(DS.Colour.secondary)
                SpeakerColourPicker(slot: Binding(get: { profile.colourSlot }, set: { setColour($0) }))
            }
            .padding(16)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Person.colourPicker)
            .presentationCompactAdaptation(.popover)
        }
    }

    /// "✓ Recognised automatically · named 18 Nov" (green), "Auto-label off · named 18 Nov", or the amber "Needs a new
    /// sample on this iPhone".
    private func statusLine(_ profile: VoiceProfile) -> some View {
        let person = PeopleListModel.person(profile, spaceIDs: [], localChannel: localChannel)
        let status = PersonScreen.status(needsSample: person.needsResample, autoLabel: profile.autoLabel,
                                         namedAt: profile.namedAt, platform: platform)
        let colour: Color = switch status.kind {
        case .recognised: SpeakerPalette.colour(slot: 3).text
        case .autoLabelOff: DS.Colour.secondary
        case .needsSample: DS.Colour.warningText
        }
        let line: Text = status.kind == .recognised
            ? Text("\(Image(systemName: "checkmark.circle.fill")) \(status.text)")
            : Text(status.text)
        return line
            .font(DS.Typo.meta)
            .fontWeight(status.kind == .recognised ? .semibold : .regular)
            .foregroundStyle(colour)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(status.text)
            .accessibilityValue(status.text)
            .accessibilityIdentifier(AX.Person.status)
    }

    // MARK: Editing

    private func nameEditor(_ profile: VoiceProfile) -> some View {
        let message = PersonScreen.checkName(draftName, current: profile.name, others: otherNames(profile)).message
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Name", text: $draftName)
                .textFieldStyle(.plain)
                .font(.title3.weight(.semibold))
                .autocorrectionDisabled()
                .inputCapitalization(.words)
                .textContentType(.name)
                .submitLabel(.done)
                .focused($nameFocused)
                .onSubmit { finishEditing(profile) }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background {
                    RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous).fill(DS.Colour.fieldFill)
                        .overlay {
                            RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                                .strokeBorder(nameFocused ? DS.Colour.accent : DS.Colour.divider,
                                              lineWidth: nameFocused ? 1.5 : 1)
                        }
                }
                .accessibilityLabel("Name")
                .accessibilityIdentifier(AX.Person.nameField)
            if let message {
                Text(message)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Person.nameMessage)
            }
            Toggle(isOn: $draftIsMe) {
                Text("This is me").font(DS.Typo.listBody.weight(.medium)).foregroundStyle(DS.Colour.ink)
            }
            .toggleStyle(.switch)
            .tint(DS.Colour.accent)
            .accessibilityIdentifier(AX.Person.isMeToggle)
        }
    }

    private func otherNames(_ profile: VoiceProfile) -> [String] {
        allProfiles.filter { $0.id != profile.id && !GoneModels.isGone($0) }.map(\.name)
    }

    private func canFinish(_ profile: VoiceProfile) -> Bool {
        switch PersonScreen.checkName(draftName, current: profile.name, others: otherNames(profile)) {
        case .empty, .duplicate: false
        case .unchanged, .rename: true
        }
    }

    private func startEditing(_ profile: VoiceProfile) {
        draftName = profile.name
        draftIsMe = profile.isMe
        isEditing = true
        Task { @MainActor in
            await Task.yield()
            nameFocused = true
        }
    }

    /// Done: the existing rename rules (trimmed, not empty, never another voice's name: that is a merge), then "me".
    private func finishEditing(_ profile: VoiceProfile) {
        let check = PersonScreen.checkName(draftName, current: profile.name, others: otherNames(profile))
        do {
            switch check {
            case .empty, .duplicate: return
            case .unchanged: break
            case .rename(let name): try env.store.renameProfile(profileID: profile.id, name: name)
            }
            if draftIsMe != profile.isMe { try env.store.setIsMe(profileID: draftIsMe ? profile.id : nil) }
            isEditing = false
            nameFocused = false
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    // MARK: Spaces

    @ViewBuilder
    private func spacesBlock(_ profile: VoiceProfile) -> some View {
        let spaces = Spaces.items(folders.filter { !GoneModels.isGone($0) })
        let pills = PersonScreen.spacePills(spaces: spaces, personSpaceIDs: profile.tagIDSet)
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(Array(pills.member.enumerated()), id: \.element.id) { i, space in
                    memberPill(space, index: i, profile: profile)
                }
                addPill(pills.addable, profile: profile)
            }
            if profile.isMe {
                ListFootnote(PersonScreen.meSpacesNote, id: AX.Person.meSpacesNote)
            }
        }
    }

    private func memberPill(_ space: SpaceItem, index i: Int, profile: VoiceProfile) -> some View {
        Menu {
            Button(PersonScreen.openSpace(space.name)) { router.path.append(.space(space.id)) }
                .accessibilityIdentifier(AX.Person.spaceOpen(i))
            Button(PersonScreen.removeFromSpace(space.name), role: .destructive) {
                setMembership(profile, space: space.id, adding: false)
            }
            .accessibilityIdentifier(AX.Person.spaceRemove(i))
        } label: {
            Text(space.name)
                .font(DS.Typo.chip)
                .foregroundStyle(DS.Colour.onInk)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 30)
                .background { Capsule().fill(DS.Colour.ink) }
                .contentShape(Capsule().inset(by: -Self.hitOutset(30)))
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(space.name)
        .accessibilityValue(space.name)
        .accessibilityHint("Open or remove")
        .accessibilityIdentifier(AX.Person.space(i))
    }

    private func addPill(_ addable: [SpaceItem], profile: VoiceProfile) -> some View {
        Menu {
            ForEach(Array(addable.enumerated()), id: \.element.id) { i, space in
                Button(space.name) { setMembership(profile, space: space.id, adding: true) }
                    .accessibilityIdentifier(AX.Person.addToSpaceItem(i))
            }
            if !addable.isEmpty { Divider() }
            Button(PersonScreen.newSpace) {
                newSpaceName = ""
                newSpaceShown = true
            }
            .accessibilityIdentifier(AX.Person.newSpace)
        } label: {
            Label(PersonScreen.addToSpace, systemImage: "plus")
                .font(DS.Typo.chip)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background {
                    Capsule().strokeBorder(DS.Colour.secondary.opacity(0.6),
                                           style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }
                .contentShape(Capsule().inset(by: -Self.hitOutset(30)))
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(PersonScreen.addToSpace)
        .accessibilityIdentifier(AX.Person.addToSpace)
    }

    /// The space's people after adding or removing this person, through the spaces API (`setPeople`).
    private func setMembership(_ profile: VoiceProfile, space spaceID: UUID, adding: Bool) {
        let current = Set(allProfiles.filter { !GoneModels.isGone($0) && $0.hasTag(spaceID) }.map(\.id))
        do {
            try env.store.setPeople(PersonScreen.people(current, changing: profile.id, adding: adding),
                                    inSpace: spaceID)
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    /// "New Space…": creates the space (the tag rules for its name) and puts this person in it.
    private func createSpaceAndAdd() {
        let name = newSpaceName
        newSpaceName = ""
        let check = Spaces.checkName(name, among: folders.filter { !GoneModels.isGone($0) })
        guard check.name != nil else {
            errorText = check.message ?? "Enter a name."
            return
        }
        guard let profile = matches.first, !GoneModels.isGone(profile) else { return }
        do {
            let id = try env.store.createSpace(name: name)
            setMembership(profile, space: id, adding: true)
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    // MARK: Tiles and Said recently

    /// "12 recordings", "3 h 40 min talk time", "Yesterday last heard" (boards P-Person and M-People).
    private func tilesBlock(_ page: PersonPageData) -> some View {
        let count = page.appearances.count
        let lastHeard = page.appearances.first.map { PeopleScreen.day($0.createdAt, now: env.clock.now) } ?? ""
        return HStack(alignment: .top, spacing: 8) {
            tile("\(count)", caption: count == 1 ? "recording" : "recordings", name: "recordings")
            tile(TimelineRow.duration(page.talkSeconds), caption: "talk time", name: "talkTime")
            tile(lastHeard, caption: "last heard", name: "lastHeard")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Person.tiles)
    }

    private func tile(_ value: String, caption: String, name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(DS.Typo.listBody.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colour.neutralFill)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(caption)")
        .accessibilityValue(value)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier(AX.Person.tile(name))
    }

    /// The newest stored sample quotes, each with a play disc for its clip ("Site handover with Karan · 0:04").
    private func saidRecentlyBlock(_ page: PersonPageData, slot: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeading("Said recently", style: .list, id: AX.Person.saidRecently)
            ListCard {
                ForEach(Array(page.said.enumerated()), id: \.element.id) { i, said in
                    saidRow(said, index: i, slot: slot, state: page.samples.clipStates[said.id] ?? .noClip)
                }
            }
        }
    }

    private func saidRow(_ said: PersonPageData.Said, index i: Int, slot: Int, state: SampleClipState) -> some View {
        // Its own clip id, so the sample's row under Advanced does not show as playing too.
        let clipID = "said." + said.id.uuidString
        let isPlaying = env.player.playingClipID == clipID
        let play = {
            guard case .playable(let fileName, let range) = state else { return }
            if isPlaying {
                env.player.stop()
            } else {
                env.player.playClip(url: env.paths.audioURL(fileName: fileName), range: range, id: clipID)
            }
        }
        return HStack(alignment: .center, spacing: 10) {
            Button(action: play) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(state.isPlayable ? DS.Colour.accentText : DS.Colour.tertiary)
                    .frame(width: 26, height: 26)
                    .background { Circle().fill(state.isPlayable ? DS.Colour.accentFill : DS.Colour.neutralFill) }
                    .frame(width: 32, height: 32)
                    .contentShape(Circle().inset(by: -Self.hitOutset(32)))
            }
            .buttonStyle(.plain)
            .disabled(!state.isPlayable)
            .accessibilityLabel(isPlaying ? "Pause" : "Play what they said")
            .accessibilityIdentifier(AX.Person.saidRecentlyPlay(i))

            VStack(alignment: .leading, spacing: 2) {
                Text("\u{201C}\(said.quote)\u{201D}")
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let caption = said.caption {
                    Text(caption)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Person.saidRecentlyQuote(i))
        }
        .padding(.vertical, 6)
        .frame(minHeight: rowHeight)
    }

    private func isSaidClip(_ id: String) -> Bool { id.hasPrefix("said.") }

    // MARK: Advanced

    /// Closed by default; open by itself while the voice needs a new sample on this device (its samples are then what
    /// the page is about); a choice by hand holds while the page is up.
    private func isAdvancedOpen(_ profile: VoiceProfile) -> Bool {
        if let advancedChosen { return advancedChosen }
        return PeopleListModel.person(profile, spaceIDs: [], localChannel: localChannel).needsResample
    }

    /// "Advanced: how Transcribe knows this voice" over "5 samples · 12 recordings": opens and closes the voice's
    /// own settings below it.
    private func advancedHeader(_ profile: VoiceProfile, page: PersonPageData) -> some View {
        let open = isAdvancedOpen(profile)
        let summary = ContactCopy.voiceSummary(samples: profile.sortedSamples.count,
                                               recordings: page.appearances.count)
        return Button { advancedChosen = !open } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.advancedTitle)
                        .font(DS.Typo.listBody.weight(.semibold))
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(summary)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .rotationEffect(.degrees(open ? 180 : 0))
                    .accessibilityHidden(true)
            }
            // A full-width block among the cards: their text edges and corner (`ListCard`: 12 / 12 on the Mac, 16 / 14
            // on the iPhone), so its words and chevron line up with the rows above.
            #if os(macOS)
            .padding(.horizontal, 12)
            #else
            .padding(.leading, 16)
            .padding(.trailing, 14)
            #endif
            .padding(.vertical, 10)
            .frame(minHeight: rowHeight)
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.list, style: .continuous).fill(DS.Colour.neutralFill)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.advancedTitle). \(summary)")
        .accessibilityValue(open ? "expanded" : "collapsed")
        .accessibilityHint(open ? "Hides the voice samples, auto-label, merge and forget"
                                : "Shows the voice samples, auto-label, merge and forget")
        .accessibilityAddTraits([.isButton, .isHeader])
        .accessibilityIdentifier(AX.Person.advanced)
    }

    private static let advancedTitle = "Advanced: how Transcribe knows this voice"

    // MARK: Auto-label

    private func autoLabelCard(_ profile: VoiceProfile) -> some View {
        ListCard {
            Toggle(isOn: Binding(get: { profile.autoLabel }, set: { setAutoLabel($0) })) {
                Text("Auto-label in new recordings")
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.ink)
            }
            .toggleStyle(.switch)
            .tint(DS.Colour.accent)
            .frame(minHeight: rowHeight)
            .accessibilityIdentifier(AX.Person.autoLabel)
        }
    }

    // MARK: Samples

    private func samplesBlock(_ profile: VoiceProfile, model: VoiceSampleGroupsView) -> some View {
        let samples = profile.sortedSamples
        #if os(macOS)
        let expanded: Set<String>? = nil
        #else
        let expanded: Set<String>? = expandedGroups
        #endif
        let items = PersonSamples.items(model, localChannel: localChannel, expanded: expanded)
        let firstKey = items.first.flatMap { item -> String? in
            if case .header(let h) = item { return h.key } else { return nil }
        }
        return VStack(alignment: .leading, spacing: 6) {
            SectionHeading("Voice samples", trailing: PersonScreen.samplesText(samples.count), style: .list,
                           id: AX.Person.samples)
            if platform == .mac {
                ListFootnote(model.showsNote ? VoiceSampleGroups.groupedNote : VoiceSampleGroups.defaultNote,
                             id: AX.Person.samplesNote)
                    .padding(.bottom, 2)
            }
            ListCard {
                ForEach(items) { item in
                    switch item {
                    case .header(let header):
                        groupHeader(header, model: model, samples: samples, profile: profile, firstKey: firstKey)
                    case .sample(let i, _):
                        if samples.indices.contains(i) {
                            sampleRow(samples[i], index: i, slot: profile.colourSlot,
                                      state: model.clipStates[samples[i].id] ?? .noClip)
                        }
                    }
                }
                Button { sheet = .addSample } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 32)
                        Text("Add a sample from a recording").font(DS.Typo.listBody.weight(.medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minHeight: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Person.addSample)
            }
            // Anchored to the card so the iOS 27 popover points at the samples.
            .confirmationDialog("Remove this sample?",
                                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                                titleVisibility: .visible) {
                Button("Remove Sample", role: .destructive) {
                    if let id = pendingRemoval { removeSample(id) }
                }
                .accessibilityIdentifier(AX.Person.removeSampleConfirm)
                Button("Cancel", role: .cancel) { pendingRemoval = nil }
            } message: {
                Text("\(profile.name) may be recognised less reliably.")
            }
            .groupLabelAlert(editor: $labelEditor, voiceName: profile.name,
                             onSave: { editor, text in saveGroupLabel(editor, text: text) },
                             onRemove: { editor in removeGroupLabel(editor) })
        }
    }

    /// A sound group's header: a play disc, "Close · 2" with where it was heard, "Edit" or "Label", and on the iPhone a
    /// chevron (the header expands or collapses its samples).
    private func groupHeader(_ header: PersonSamples.Header, model: VoiceSampleGroupsView, samples: [VoiceSample],
                             profile: VoiceProfile, firstKey: String?) -> some View {
        let memberIDs = Set(header.sampleIndexes.compactMap { samples.indices.contains($0) ? samples[$0].id.uuidString : nil })
        let isPlaying = env.player.playingClipID.map { memberIDs.contains($0) } ?? false
        let canPlay = header.playSampleID.flatMap { model.clipStates[$0] }?.isPlayable ?? false
        return HStack(alignment: .center, spacing: 10) {
            Button { playGroup(header, isPlaying: isPlaying, clipStates: model.clipStates) } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DS.Colour.onInk)
                    .frame(width: 32, height: 32)
                    .background { Circle().fill(DS.Colour.ink) }
                    .contentShape(Circle().inset(by: -Self.hitOutset(32)))
            }
            .buttonStyle(.plain)
            .opacity(canPlay ? 1 : 0)
            .disabled(!canPlay)
            .accessibilityHidden(!canPlay)
            .accessibilityLabel(isPlaying ? "Pause \(Self.groupName(header))" : "Play \(Self.groupName(header))")
            .accessibilityIdentifier(AX.Person.groupPlay(header.index))

            headerTitle(header, firstKey: firstKey)

            if let action = header.labelAction, let ref = header.ref {
                LinkButton(action, font: DS.Typo.chip) {
                    let label = model.channels.flatMap(\.groups).first { $0.ref.key == ref.key }?.title ?? ""
                    labelEditor = GroupLabelEditor(ref: ref, text: header.isLabelled ? label : "",
                                                   isLabelled: header.isLabelled)
                }
                .accessibilityLabel(header.isLabelled ? "Edit label \(Self.groupName(header))" : "Label \(Self.groupName(header))")
                .accessibilityIdentifier(AX.Person.groupEdit(header.index))
            }
        }
        .frame(minHeight: rowHeight)
    }

    /// A group's name without its count ("Close · 3" → "Close"), for its buttons' spoken labels.
    private static func groupName(_ header: PersonSamples.Header) -> String {
        let suffix = " · \(header.sampleIndexes.count)"
        return header.title.hasSuffix(suffix) ? String(header.title.dropLast(suffix.count)) : header.title
    }

    @ViewBuilder
    private func headerTitle(_ header: PersonSamples.Header, firstKey: String?) -> some View {
        let text = VStack(alignment: .leading, spacing: 2) {
            Text(header.title)
                .font(DS.Typo.listBody.weight(.semibold))
                .foregroundStyle(header.isLabelled || header.ref == nil ? DS.Colour.ink : DS.Colour.secondary)
                .lineLimit(1)
            if let subtitle = header.subtitle {
                Text(subtitle)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
        text
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(header.title)
            .accessibilityIdentifier(AX.Person.group(header.index))
        #else
        Button {
            expandedGroups = PersonSamples.toggling(header.key, in: expandedGroups, firstKey: firstKey)
        } label: {
            HStack(spacing: 8) {
                text
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .rotationEffect(.degrees(header.isExpanded ? 0 : -90))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(header.subtitle.map { "\(header.title), \($0)" } ?? header.title)
        .accessibilityValue(header.isExpanded ? "expanded" : "collapsed")
        .accessibilityIdentifier(AX.Person.group(header.index))
        #endif
    }

    /// A sample: a play disc in the person's colour, the quote, how it was learned (or why it cannot play here), its
    /// length and "Sample options".
    private func sampleRow(_ sample: VoiceSample, index i: Int, slot: Int, state: SampleClipState) -> some View {
        let clipID = sample.id.uuidString
        let isPlaying = env.player.playingClipID == clipID
        let quote = sample.quote ?? "Voice sample \(i + 1)"
        // Whole seconds, rounded to nearest: a 2.95 s clip reads "0:03" (DisplayFormat rounds down).
        let duration = (sample.clipRange?.duration ?? sample.speechSeconds).rounded()
        let origin = VoicesListModel.sampleCaption(origin: sample.origin, speechSeconds: sample.speechSeconds)
        let unavailable = state.caption(env.copy)
        let caption = unavailable.map { "\(origin) · \($0)" } ?? origin
        let play = {
            guard case .playable(let fileName, let range) = state else { return }
            if isPlaying {
                env.player.stop()
            } else {
                env.player.playClip(url: env.paths.audioURL(fileName: fileName), range: range, id: clipID)
            }
        }
        return HStack(alignment: .center, spacing: 10) {
            Button(action: play) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(state.isPlayable ? SpeakerPalette.mark(slot: slot) : DS.Colour.tertiary)
                    .frame(width: 26, height: 26)
                    .background {
                        Circle().fill(state.isPlayable ? SpeakerPalette.colour(slot: slot).dot : DS.Colour.neutralFill)
                    }
                    .frame(width: 32, height: 32)
                    .contentShape(Circle().inset(by: -Self.hitOutset(32)))
            }
            .buttonStyle(.plain)
            .disabled(!state.isPlayable)
            .accessibilityLabel(unavailable.map { "Sample: \(quote). \($0)" }
                ?? "\(isPlaying ? "Pause" : "Play") sample: \(quote), \(DisplayFormat.spokenDuration(duration))")
            .accessibilityIdentifier(AX.Person.sample(i))

            VStack(alignment: .leading, spacing: 2) {
                Text("\u{201C}\(quote)\u{201D}")
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(caption)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Person.sampleOrigin(i))

            Text(DisplayFormat.duration(duration))
                .font(DS.Typo.mono)
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)

            Menu {
                Button(role: .destructive) { pendingRemoval = sample.id } label: {
                    Label("Remove Sample", systemImage: "trash")
                }
                .accessibilityIdentifier(AX.Person.sampleRemove(i))
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: DS.Space.hit, height: DS.Space.hit)
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("Sample options")
            .accessibilityIdentifier(AX.Person.sampleOptions(i))
        }
        .frame(minHeight: rowHeight)
        .contextMenu {
            Button(role: .destructive) { pendingRemoval = sample.id } label: {
                Label("Remove Sample", systemImage: "trash")
            }
        }
    }

    /// Plays a clip of the group (its first representative that can play here), or stops one of its clips.
    private func playGroup(_ header: PersonSamples.Header, isPlaying: Bool, clipStates: [UUID: SampleClipState]) {
        if isPlaying { env.player.stop(); return }
        guard let id = header.playSampleID, case .playable(let fileName, let range)? = clipStates[id] else { return }
        env.player.playClip(url: env.paths.audioURL(fileName: fileName), range: range, id: id.uuidString)
    }

    private func isSampleClip(_ id: String) -> Bool {
        matches.first?.samples.contains { $0.id.uuidString == id } ?? false
    }

    // MARK: Appears in

    private func appearsInBlock(_ appearances: [Recording]) -> some View {
        let limit = PersonScreen.appearsInLimit(platform: platform)
        let shown = Array(appearances.prefix(limit))
        return VStack(alignment: .leading, spacing: 6) {
            SectionHeading("Recent recordings", trailing: PersonScreen.recordingsText(appearances.count), style: .list)
            ListCard {
                if appearances.isEmpty {
                    Text(env.copy.notInAnyRecording)
                        .font(DS.Typo.listBody)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 14)
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, rec in
                    Button { router.showTranscript(rec.id) } label: {
                        HStack(spacing: 10) {
                            Text(rec.displayTitle)
                                .font(DS.Typo.listBody)
                                .foregroundStyle(DS.Colour.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(TimelineRow.duration(rec.duration))
                                .font(DS.Typo.meta)
                                .monospacedDigit()
                                .foregroundStyle(DS.Colour.secondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DS.Colour.chevron)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(rec.displayTitle), \(DisplayFormat.spokenDuration(rec.duration))")
                    .accessibilityIdentifier(AX.Person.appearsIn(i))
                }
                // Every recording they are in: Search with this person alone (`Router.showRecordings(person:)`; the
                // Mac's home with the person in its search).
                if appearances.count > limit {
                    Button { router.showRecordings(person: profileID) } label: {
                        Text(PersonScreen.showAllText(appearances.count))
                            .font(DS.Typo.listBody.weight(.medium))
                            .foregroundStyle(DS.Colour.accentText)
                            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Person.showAll)
                }
            }
        }
    }

    // MARK: Merge and forget

    private func actionsBlock(_ profile: VoiceProfile) -> some View {
        let hasOthers = !otherNames(profile).isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            ListCard {
                Button { sheet = .merge } label: {
                    Text(PersonScreen.mergeTitle(platform: platform))
                        .font(DS.Typo.listBody)
                        .foregroundStyle(DS.Colour.accentText)
                        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasOthers)
                .opacity(hasOthers ? 1 : 0.5)
                .accessibilityIdentifier(AX.Person.merge)

                Button(role: .destructive) { confirmForget = true } label: {
                    Text(PersonScreen.forgetTitle(platform: platform))
                        .font(DS.Typo.listBody)
                        .foregroundStyle(DS.Colour.destructive)
                        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Person.forget)
                // Anchored to the row so the iOS 27 popover points at it.
                .confirmationDialog("Forget \(profile.name)?", isPresented: $confirmForget, titleVisibility: .visible) {
                    Button("Forget", role: .destructive) { forget(profile) }
                        .accessibilityIdentifier(AX.Person.forgetConfirm)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(env.copy.forgetVoiceMessage(profile.name))
                }
            }
            if platform == .mac {
                ListFootnote(PersonScreen.pastTranscriptsNote, id: AX.Person.pastTranscriptsNote)
            }
        }
    }

    // MARK: Contact and sharing (release 2)

    /// "Link a Contact…": links the picked contact to this voice (here, and through its fingerprints on the user's other
    /// devices from V12; one voice per contact).
    private func linkContact(_ card: ContactCard) {
        guard let book = env.contacts else { return }
        do {
            try book.link(card.identifier, toProfile: profileID)
            showToast(ContactCopy.linkedToast(card.fullName))
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    /// "Unlink Contact": the voice keeps its name, samples and everything else.
    private func unlinkContact(_ profile: VoiceProfile) {
        guard let book = env.contacts else { return }
        do {
            try book.unlink(profile: profile.id)
            showToast(ContactCopy.unlinkedToast)
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    /// "Edit in Contacts…": Apple's contact view on the iPhone, the Contacts app on the Mac (real Contacts only).
    private func editInContacts(_ profile: VoiceProfile) {
        guard let id = profile.contactIdentifier, let system = env.contacts?.access as? SystemContacts else { return }
        ContactPresenter.show(identifier: id, contacts: system)
    }

    /// "Sharing": the first person you share with who is linked to this voice, what they get and how far along the
    /// invitation is. Nil with no sharing (sync off), or nobody linked.
    private func sharingSection(_ profile: VoiceProfile) -> PersonSharingSection? {
        guard let owner = env.sync?.sharing,
              let person = owner.people().first(where: { $0.linkedVoiceProfileID == profile.id && !GoneModels.isGone($0) })
        else { return nil }
        let personID = person.id
        var items: [(title: String, level: ShareLevel)] = []
        if let index = owner.index() {
            let targets = index.targets(personID: personID)
            for target in targets.recordings {
                guard let title = recordings.first(where: { $0.id == target.id })?.displayTitle else { continue }
                items.append((title: title, level: target.level))
            }
            for target in targets.tags { items.append((title: target.tag.name, level: target.level)) }
        }
        return PersonSharingSection.make(personID: personID, name: person.label,
                                         status: owner.personStatus(personID: personID), items: items)
    }

    /// "Send Invite Again…" / "Invite Karan…": the person's page in Settings, which opens the invitation at once.
    private func sharingAction(_ section: PersonSharingSection) {
        guard section.action != nil else { return }
        // Release 2: a voice linked to a readable contact invites through Messages or Mail (tranche 4.3). Invites only:
        // the Contact card ships without them (`ContactsOnPersonRelease`), so this checks `ContactInvitesRelease` itself
        // and, with invites off, opens Settings' person page as before.
        if ContactInvitesRelease.isOn, let profile = matches.first, let card = env.contacts?.card(for: profile) {
            let more = card.phones.map { InviteAddressOption(address: .phone($0.value), label: $0.label) }
                + card.emails.map { InviteAddressOption(address: .email($0.value), label: $0.label) }
            let recordings = Set(profile.speakers.compactMap { $0.recording?.id }).count
            var recipient = InviteRecipient.make(card: card, voiceName: profile.name)
            if !card.fullName.isEmpty { recipient.name = card.fullName }   // the card shows "Karan Mehta"
            inviting = InviteContactRequest(
                recipient: recipient, more: more,
                subtitle: card.detailLine, givenName: card.givenName.isEmpty ? nil : card.givenName,
                voice: InviteVoice(id: profile.id, name: profile.name, slot: profile.colourSlot, recordings: recordings),
                personID: section.personID)
            return
        }
        SharingNavigation.shared.inviteOnOpen = section.personID
        router.path.append(.sharePerson(section.personID))
    }

    // MARK: Store calls

    private func setColour(_ slot: Int) {
        do { try env.store.setProfileColour(profileID: profileID, slot: slot) } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    private func setAutoLabel(_ on: Bool) {
        do { try env.store.setAutoLabel(profileID: profileID, on) } catch { errorText = PersonErrors.describe(error) }
    }

    private func removeSample(_ id: UUID) {
        pendingRemoval = nil
        if env.player.playingClipID == id.uuidString { env.player.stop() }
        do {
            try env.store.removeSample(id: id)
            showToast("Sample removed")
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    private func saveGroupLabel(_ editor: GroupLabelEditor, text: String) {
        do { try env.store.setGroupLabel(editor.ref, text: text) } catch { groupLabelFailed(error) }
    }

    private func removeGroupLabel(_ editor: GroupLabelEditor) {
        do { try env.store.removeGroupLabel(editor.ref) } catch { groupLabelFailed(error) }
    }

    /// A group that changed under the alert is not an error: say so and let the user try again.
    private func groupLabelFailed(_ error: any Error) {
        if case StoreError.groupChanged = error {
            showToast(PersonErrors.groupChangedText)
        } else {
            errorText = PersonErrors.describe(error)
        }
    }

    private func showToast(_ text: String) {
        toastText = nil
        Task { @MainActor in
            await Task.yield()
            toastText = text
        }
    }

    private func forget(_ profile: VoiceProfile) {
        env.player.stop()
        do {
            try env.store.forgetProfile(profile.id)
            popSelf()
        } catch {
            errorText = PersonErrors.describe(error)
        }
    }

    /// Takes this page (and anything pushed over it) off the path.
    private func popSelf() {
        if let i = router.path.lastIndex(of: .person(profileID)) {
            router.path.removeSubrange(i...)
        }
    }

    @ViewBuilder
    private func sheetView(_ sheet: PersonSheet) -> some View {
        switch sheet {
        case .merge:
            VoiceMergeSheet(profileID: profileID) {
                self.sheet = nil
                popSelf()
            }
        case .addSample:
            VoiceAddSampleSheet(profileID: profileID) { message in
                self.sheet = nil
                toastText = nil
                Task { @MainActor in
                    // Let the sheet go before the toast appears, so it shows on this page.
                    try? await Task.sleep(for: .milliseconds(350))
                    toastText = message
                }
            }
        }
    }

    private var rowHeight: CGFloat {
        #if os(macOS)
        36
        #else
        52
        #endif
    }
}

/// The sheets a person's page presents: today's merge and add-sample sheets.
enum PersonSheet: String, Identifiable {
    case merge
    case addSample

    var id: String { rawValue }
}

/// What a person's page works out from the library (performance, 2026-12-17; `redesign-status.md`): the sound groups
/// (`VoiceSampleGroups.build`: every sample's vector compared with the others, and a look at the disk for each clip)
/// and the recordings the voice appears in. Until then both were worked out on every draw of the page, and a draw came
/// with every keystroke in the name field, toast, playback change and audio sync revision.
@MainActor
struct PersonPageData {
    /// Where the voice's samples' audio stands, while one of them is not on this device: a sample turns playable when its
    /// recording's audio lands (`AudioSync.state(of:)`).
    struct AudioKey: Equatable {
        var revision: Int
        var syncEnabled: Bool
        var syncAudio: Bool
        var status: SyncStatus
    }

    /// What it is made from: the voice, the library's saves while the page is up (and the query's count, so a query that
    /// refreshes after the save is read again), this device's channel and, while it matters, the audio.
    struct Key: Equatable {
        var profileID: UUID
        var saves: Int
        var recordings: Int
        var channel: String
        var audio: AudioKey?
    }

    /// A stored sample's quote, for "Said recently".
    struct Said: Identifiable {
        /// The sample's id (its clip state is `samples.clipStates[id]`).
        let id: UUID
        let quote: String
        /// "Site handover with Karan · 0:04": the source recording's title while it is here, and where the clip starts.
        let caption: String?
    }

    let samples: VoiceSampleGroupsView
    let appearances: [Recording]
    /// How long the person spoke in the recordings they are named in: the sum of their speakers' `totalSeconds`.
    let talkSeconds: Double
    /// The two newest samples that kept a quote, newest first.
    let said: [Said]
    /// A sample's audio is not on this device, so its state follows audio sync (the key reads `AudioKey`).
    let watchesAudio: Bool

    init(profile: VoiceProfile, recordings: [Recording], localChannel: String, env: AppEnvironment) {
        let byID = Dictionary(recordings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Audio sync's state per source recording, so a sample turns playable when its recording's audio lands.
        let audio = env.sync?.audio
        samples = VoiceSampleGroups.build(profile: profile, recordingsByID: byID, localChannel: localChannel,
                                          paths: env.paths,
                                          audioState: audio.map { audio in
                                              { id in byID[id].map(audio.state(of:)) }
                                          })
        appearances = PersonScreen.appearances(of: profile)
        talkSeconds = profile.speakers.reduce(0) { sum, speaker in
            speaker.recording == nil ? sum : sum + speaker.totalSeconds
        }
        said = profile.sortedSamples.reversed().compactMap { sample -> Said? in
            guard let quote = sample.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty
            else { return nil }
            var parts: [String] = []
            if let id = sample.sourceRecordingID, let recording = byID[id] { parts.append(recording.displayTitle) }
            if let start = sample.clipStart { parts.append(DisplayFormat.duration(start)) }
            return Said(id: sample.id, quote: quote, caption: parts.isEmpty ? nil : parts.joined(separator: " · "))
        }
        .prefix(2).map { $0 }
        watchesAudio = samples.clipStates.values.contains { state in
            switch state {
            case .audioElsewhere, .audioDownloading, .audioInICloud: true
            case .playable, .recordingDeleted, .noClip: false
            }
        }
    }
}
