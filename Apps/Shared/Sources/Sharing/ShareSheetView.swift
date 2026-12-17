import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The new share sheet (redesign of 2026-12-16; boards SH-iPhone-ShareSheet and SH-iPhone-Paired; `contact-sharing.md`
/// "The share sheet"), on both apps (decision 6), shown by `ShareWithSheet` under the new home until the swap.
///
/// Top to bottom: Cancel, "Share" over the target, ⋯ (Manage People…); "They get" (one Summary / Transcript / Audio
/// control and its line); "People" (a row per person you share with, ticked or not, with its state line; Add Person…
/// at the foot); release 2 on the iPhone only, "In this recording" and "Add from Contacts…" (hidden: `contactInvites`
/// is false); then the note and the one button. Everything it shows and does comes from `ShareSheetModel` (built once
/// from the sharing index, then edited in place); nothing changes until the button is pressed, which asks first when
/// someone loses something, writes `ShareSheetPlan.writes` through `ShareOwnerCoordinator.setShare`, invites the
/// people never invited one at a time (`prepareInvite` and the system invitation), then closes with its toast.
struct ShareSheetView: View {
    let request: ShareRequest
    var onOpenICloud: (() -> Void)? = nil
    var onShared: ((String) -> Void)? = nil

    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    /// The recording when the target is one (its speakers and its space); empty for a tag or a space.
    @Query private var matches: [Recording]
    @Query private var profiles: [VoiceProfile]
    @Query private var folders: [Folder]

    /// What the sheet is for now: the request, or the tag or space a row's "Change in Work’s sharing" opened in place.
    @State private var current: ShareRequest
    @State private var model: ShareSheetModel?
    /// The model as built from the index, before any edit: while `model` still equals it, a newer index (another
    /// device, the owner's pass, sync turned on) rebuilds it; once the user edited it, it stays.
    @State private var built: ShareSheetModel?
    @State private var isAdding = false
    /// Share is writing or inviting: the controls wait.
    @State private var isWorking = false
    /// The person whose invitation is being prepared ("Preparing invitation…").
    @State private var preparing: String?
    /// The question Share asks before taking something away.
    @State private var asking: ShareLevelPrompt?
    @State private var errorText: String?
    @State private var detent: PresentationDetent = .large
    /// Release 2 (iPhone): a contact pick for a speaker's Invite… or Add from Contacts… (`ContactPickRequest`).
    @State private var contactRequest: ContactPickRequest?
    /// The speaker whose Invite… started the pick (its voice gets the contact); nil for Add from Contacts….
    @State private var pickingFor: ShareSheetModel.Speaker?
    /// Invite (release 2, tranche 4.3), pushed over the sheet's content while set (`presentInvite`).
    @State private var inviting: InviteContactRequest?

    init(request: ShareRequest, onOpenICloud: (() -> Void)? = nil, onShared: ((String) -> Void)? = nil) {
        self.request = request
        self.onOpenICloud = onOpenICloud
        self.onShared = onShared
        _current = State(initialValue: request)
        let recordingID: UUID = request.target.id
        _matches = Query(filter: #Predicate<Recording> { $0.id == recordingID })
    }

    private var owner: ShareOwnerCoordinator? { env.sync?.sharing }
    private var syncOn: Bool { env.sync != nil && env.settings.syncEnabled }

    var body: some View {
        VStack(spacing: 0) {
            ShareSheetHeader(target: current.title, showsOptions: onOpenICloud == nil, isWorking: isWorking,
                             onCancel: { dismiss() }, onManagePeople: managePeople)
            ScrollView {
                content
                    .padding(.horizontal, ShareSheetMetrics.inset)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        }
        .screenBackground()
        .inviteContact($inviting) { toast in
            dismiss()
            onShared?(toast)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Share.sheet)
        .sheetSizing(minWidth: 440, minHeight: 540)
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isWorking)
        .fakeInviteSheet()
        .contactPicker($contactRequest) { card in contactPicked(card) }
        .sheet(isPresented: $isAdding) {
            if let owner {
                AddPersonForm(owner: owner) { id in added(id) }
            }
        }
        .confirmationDialog(asking?.title ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible, presenting: asking) { prompt in
            Button(prompt.confirm, role: .destructive) { apply() }
                .accessibilityIdentifier(AX.Share.confirm)
            Button(SharingCopy.cancel, role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
        .onAppear { if model == nil { build() } }
        .onChange(of: owner?.revision) { _, _ in refresh() }
        .onChange(of: syncOn) { _, on in
            model?.canEdit = on
            refresh()
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !syncOn { syncNeeded }
            if let model {
                SectionHeading(SharingCopy.sheetTheyGet, style: .list)
                LevelSegmentedControl(SharingCopy.sheetWhatTheyGet, options: ShareSheetModel.levelTitles,
                                      selection: levelBinding, explanations: ShareSheetModel.levelLines,
                                      id: AX.Share.level,
                                      optionIDs: ShareSheetModel.levelOptions.map { AX.Share.levelOption($0.rawValue) },
                                      accessibilityValues: ShareSheetModel.levelOptions.map(\.rawValue),
                                      explanationID: AX.Share.levelLine)
                    .disabled(!model.canEdit || isWorking)
                    // A role-less container on the Mac publishes no value: the tests read `share.level.state`.
                    .macStateProbe(AX.Share.level + ".state", value: model.level.rawValue)
                SectionHeading(SharingCopy.sheetPeopleHeader, style: .list)
                peopleCard(model)
                if model.showsInThisRecording {
                    SectionHeading(SharingCopy.sheetInThisRecordingHeader, style: .list)
                    ListCard {
                        ForEach(Array(model.speakers.enumerated()), id: \.element.id) { i, speaker in
                            ShareSheetSpeakerRow(speaker: speaker, index: i) { inviteSpeaker(speaker) }
                        }
                    }
                    .disabled(!model.canEdit || isWorking)
                }
                #if os(iOS)
                if model.contactInvites {
                    ListCard {
                        ShareSheetActionRow(title: SharingCopy.sheetAddFromContacts,
                                            systemImage: "person.crop.square", id: AX.Share.addFromContacts,
                                            action: addFromContacts)
                    }
                    .disabled(!model.canEdit || isWorking)
                }
                #endif
            } else if syncOn {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            }
            if let errorText {
                Text(errorText)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier(AX.Share.error)
                    .staticTextOnMac()
            }
        }
    }

    private func peopleCard(_ model: ShareSheetModel) -> some View {
        ListCard {
            ForEach(Array(model.people.enumerated()), id: \.element.id) { i, person in
                ShareSheetPersonRow(person: person, index: i, line: model.stateLine(for: person),
                                    isTicked: model.isTicked(person),
                                    canToggle: model.canToggle(person) && !isWorking,
                                    changeIn: model.changeInLink(for: person),
                                    accessibilityLabel: model.accessibilityLabel(for: person),
                                    accessibilityValue: model.accessibilityValue(for: person),
                                    onToggle: { self.model?.toggle(person.id) },
                                    onChangeIn: { openRule(of: person) })
            }
            ShareSheetActionRow(title: SharingCopy.addPersonButton, systemImage: "person.badge.plus",
                                id: AX.Share.addPerson) { isAdding = true }
                .disabled(!model.canEdit || isWorking)
        }
    }

    /// Sync off: why nothing can change, and the way to turn it on (the old sheet's words and route).
    private var syncNeeded: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SharingCopy.syncNeeded)
                .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Share.syncNeeded)
                .staticTextOnMac()
            if env.sync != nil {
                Button {
                    dismiss()
                    if let onOpenICloud { onOpenICloud() } else { router.path.append(.settingsPage(.icloud)) }
                } label: {
                    Text(SharingCopy.openICloudSettings).font(DS.Typo.meta.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.Colour.accentText)
                .accessibilityIdentifier(AX.Share.openICloud)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    /// The note over the button ("No invite needed: Sam accepted on 2 Dec.") or, while Share invites someone,
    /// "Preparing invitation…"; then the button.
    @ViewBuilder private var footer: some View {
        VStack(spacing: 8) {
            if preparing != nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(SharingCopy.preparingInvitation)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AX.Share.progress)
            } else if let note = model?.note() {
                Text(note)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier(AX.Share.note)
                    .staticTextOnMac()
            }
            ShareSheetButton(title: model?.buttonTitle ?? SharingCopy.sheetShare, role: model?.buttonRole ?? .share,
                             isEnabled: (model?.isButtonEnabled ?? false) && !isWorking, action: share)
        }
        .padding(.horizontal, ShareSheetMetrics.inset)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(DS.Colour.ground)
    }

    private var levelBinding: Binding<Int> {
        Binding(get: { model?.levelIndex ?? 1 },
                set: { model?.setLevel(index: $0) })
    }

    // MARK: Building

    /// Builds the model from the sharing index for `current` (nil while the index cannot be read).
    private func build() {
        guard let owner, let index = owner.index() else { return }
        var slots: [UUID: Int] = [:]
        for profile in profiles { slots[profile.id] = profile.colourSlot }
        let facts = ShareSheetModel.facts(owner: owner, voiceSlots: slots)
        var spaceID: UUID?
        var spaceName: String?
        var speakers: [ShareSheetModel.Speaker] = []
        if case .recording(let id) = current.target, let recording = matches.first(where: { $0.id == id }) {
            if let sid = recording.spaceID, let space = folders.first(where: { $0.id == sid && $0.isSpace }) {
                spaceID = sid
                spaceName = space.name
            }
            let contactNames = env.contacts?.contactNames(for: profiles) ?? [:]
            speakers = ShareSheetModel.speakers(of: recording, contactNames: contactNames)
        }
        let next = ShareSheetModel.make(index: index, target: current.target, title: current.title,
                                        spaceID: spaceID, spaceName: spaceName, facts: facts, speakers: speakers,
                                        contactInvites: Self.contactInvites(env), canEdit: syncOn)
        model = next
        built = next
    }

    /// A newer index: rebuild only while the user has changed nothing, so an edit is never lost.
    private func refresh() {
        guard !isWorking else { return }
        if model == nil || model == built { build() }
    }

    // MARK: Actions

    /// Share / Update Sharing / Stop Sharing: asks first when someone loses something (read from the index now);
    /// refuses when that cannot be read.
    private func share() {
        guard let owner, let model, model.isButtonEnabled, !isWorking else { return }
        errorText = nil
        switch model.confirmation(index: owner.freshIndex(), target: current.target) {
        case .apply: apply()
        case .ask(let prompt): asking = prompt
        case .refuse: errorText = SharingCopy.couldntChangeLevel
        }
    }

    /// Writes the plan, then invites the people never invited, one at a time, then closes with the toast. A write that
    /// fails, or an invitation that is cancelled or fails, keeps the sheet open, rebuilt from what was saved.
    private func apply() {
        guard let owner, let model, !isWorking else { return }
        let plan = model.plan
        let toast = model.doneToast
        let target = current.target
        var names: [UUID: String] = [:]
        for person in model.people { names[person.id] = person.name }
        isWorking = true
        errorText = nil
        do {
            for write in plan.writes {
                try owner.setShare(personID: write.personID, target: target, level: write.to)
            }
        } catch {
            isWorking = false
            errorText = SharingCopy.couldntChangeLevel
            build()
            return
        }
        Task { @MainActor in
            for personID in plan.invites {
                let step = await invite(owner, personID: personID, name: names[personID] ?? "")
                if case .stop(let error) = step {
                    isWorking = false
                    errorText = error
                    build()
                    return
                }
            }
            isWorking = false
            dismiss()
            onShared?(toast)
        }
    }

    /// One person's invitation: prepare it, show the system's (or, in UI tests, the fake) invitation UI, and say what
    /// the sheet does next.
    private func invite(_ owner: ShareOwnerCoordinator, personID: UUID, name: String) async -> ShareSheetInviteStep {
        preparing = name
        let handle: SystemShareHandle?
        do { handle = try await owner.prepareInvite(personID: personID) } catch { handle = nil }
        preparing = nil
        guard let handle else { return ShareSheetInviteStep.couldNotPrepare }
        let outcome = await ShareInvite.presenter.present(handle, personName: name)
        owner.inviteFinished(personID: personID, outcome: outcome)
        return ShareSheetInviteStep.after(outcome, name: name, platform: DevicePlatform.current)
    }

    /// Add Person… made someone: they join People, ticked; nothing is written or sent until Share.
    private func added(_ id: UUID) {
        let name = owner?.person(id)?.label ?? ""
        model?.add(ShareSheetModel.Person(id: id, name: name, pairing: .notInvited))
    }

    /// "Change in Work’s sharing": the sheet shows that tag's or space's sharing in place.
    private func openRule(of person: ShareSheetModel.Person) {
        guard let target = person.viaTarget, !isWorking else { return }
        current = ShareRequest(target: target, title: person.viaRuleName ?? "")
        errorText = nil
        model = nil
        built = nil
        build()
    }

    /// ⋯ → Manage People…: Settings → Sharing (the iPhone pushes it; the Mac opens the Settings window there).
    private func managePeople() {
        dismiss()
        router.path.append(.settingsPage(.sharing))
    }

    // MARK: Contacts (release 2, iPhone)

    /// Opens Invite (tranche 4.3) over the sheet for a contact, sharing this sheet's target at its level: from a
    /// speaker's Invite… (with the voice) or Add from Contacts… (no voice unless the contact is already linked to one).
    /// `more` holds the contact's labelled addresses beyond `recipient`'s phone and email; `subtitle` "Site lead ·
    /// Northside Build".
    func presentInvite(_ recipient: InviteRecipient, more: [InviteAddressOption] = [], subtitle: String? = nil,
                       givenName: String? = nil, voiceProfileID: UUID? = nil) {
        guard !isWorking else { return }
        var voice: InviteVoice?
        if let id = voiceProfileID, let profile = profiles.first(where: { $0.id == id }) {
            let recordings = Set(profile.speakers.compactMap { $0.recording?.id }).count
            voice = InviteVoice(id: id, name: profile.name, slot: profile.colourSlot, recordings: recordings)
        }
        detent = .large
        errorText = nil
        inviting = InviteContactRequest(recipient: recipient, more: more, subtitle: subtitle, givenName: givenName,
                                        voice: voice, target: current.target, targetTitle: current.title,
                                        level: model?.level)
    }

    /// "In this recording" and "Add from Contacts…": the iPhone with Contacts (`AppEnvironment.contacts`; nil on the
    /// Mac, decision 6, and in test runs that seed no contacts) and with invites on (`ContactInvitesRelease`, off in
    /// Release builds): Contacts on a person ships without invites, so having Contacts alone shows neither.
    private static func contactInvites(_ env: AppEnvironment) -> Bool {
        #if os(iOS)
        env.contacts != nil && ContactInvitesRelease.isOn
        #else
        false
        #endif
    }

    /// Invite… on a speaker: a voice whose contact reads goes straight to Invite; otherwise the picker opens with the
    /// speaker's name in its search, and the contact picked is linked to the voice first (`contact-sharing.md` "Invite
    /// a contact": "it links the contact to that voice").
    private func inviteSpeaker(_ speaker: ShareSheetModel.Speaker) {
        guard let book = env.contacts else { return }
        if let profile = profiles.first(where: { $0.id == speaker.voiceProfileID }), let card = book.card(for: profile) {
            inviteContact(InviteRecipient.make(card: card, voiceName: speaker.name), card: card)
            return
        }
        pickingFor = speaker
        contactRequest = ContactPickRequest(query: speaker.name)
    }

    /// Add from Contacts…: the picker with an empty search, then Invite. A contact already linked to a voice is invited
    /// under that voice's name.
    private func addFromContacts() {
        pickingFor = nil
        contactRequest = ContactPickRequest()
    }

    private func contactPicked(_ card: ContactCard) {
        guard let book = env.contacts else { return }
        let speaker = pickingFor
        pickingFor = nil
        if let speaker {
            do { try book.link(card.identifier, toProfile: speaker.voiceProfileID) } catch {
                errorText = PersonErrors.describe(error)
                return
            }
            inviteContact(InviteRecipient.make(card: card, voiceName: speaker.name), card: card)
            return
        }
        let linked = book.profileID(forContact: card.identifier)
        let voiceName = linked.flatMap { id in profiles.first { $0.id == id }?.name }
        inviteContact(InviteRecipient.make(card: card, voiceName: voiceName), card: card)
    }

    /// Invite for this contact (`InviteContactView`, pushed inside the sheet): every labelled number and address of the
    /// card beyond the recipient's own, the job line, and the voice the contact is linked to, if any.
    private func inviteContact(_ recipient: InviteRecipient, card: ContactCard) {
        // Invite's card shows the contact as Contacts names it ("Karan Mehta"); the person's label comes from the
        // voice, else the given name (`InviteContactModel.personLabel`).
        var recipient = recipient
        if !card.fullName.isEmpty { recipient.name = card.fullName }
        let more = card.phones.map { InviteAddressOption(address: .phone($0.value), label: $0.label) }
            + card.emails.map { InviteAddressOption(address: .email($0.value), label: $0.label) }
        let voiceID = env.contacts?.profileID(forContact: card.identifier)
        presentInvite(recipient, more: more, subtitle: card.detailLine, givenName: card.givenName.isEmpty ? nil : card.givenName,
                      voiceProfileID: voiceID)
    }
}
