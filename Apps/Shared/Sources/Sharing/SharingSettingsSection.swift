import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Sharing (`sharing-ui.md` "Owner screens"): the people the owner shares with (label, what they get, and
/// their status), Add Person…, the people who share with this account (each with Stop Receiving…), Paste Invite Link…
/// (`PasteInviteLinkSheet`, M24), and the footnotes. The iPhone's page (`settings:sharing`) and the Mac's Sharing tab.
///
/// Sharing needs Sync with iCloud on: with it off the sync-needed line and Open iCloud Settings show, Add Person… is
/// disabled and the people read "Paused" (with the paused line); Stop Sharing with a person still works.
struct SharingSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var isAdding = false
    @State private var isPasting = false
    @State private var leaving: SharedSenderItem?
    @State private var toast = SettingsToast()
    @State private var errorText: String?
    @Environment(\.settingsRedesign) private var redesign

    private var syncOn: Bool { env.sync != nil && env.settings.syncEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: redesign ? SettingsListMetrics.pageSpacing : 0) {
            if !redesign { SettingsSectionHeader(SharingCopy.settingsTitle) }
            statusLines
            if let owner = env.sync?.sharing {
                if redesign { listPeople(owner) } else { people(owner) }
            }
            if let shared = env.sharedWithMe {
                if redesign { listSenders(shared) } else { senders(shared) }
            }
            if redesign {
                SettingsListFootnote(SettingsPagesModel.sharingFootnote(receives: env.sharedWithMe?.hasSenders ?? false,
                                                                        platform: .current),
                                     id: AX.Sharing.footnote)
            } else {
                SettingsFootnote(footnote)
                    .accessibilityIdentifier(AX.Sharing.footnote)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Sharing.section)
        .toast(toast.text, systemImage: toast.icon, id: AX.Sharing.toast)
        .sheet(isPresented: $isPasting) { PasteInviteLinkSheet() }
        .sheet(isPresented: $isAdding) {
            if let owner = env.sync?.sharing {
                AddPersonForm(owner: owner) { id in
                    SharingNavigation.shared.inviteOnOpen = id
                    router.path.append(.sharePerson(id))
                }
            }
        }
    }

    // MARK: Status

    @ViewBuilder private var statusLines: some View {
        let owner = env.sync?.sharing
        if !syncOn {
            line(SharingCopy.syncNeeded, id: AX.Sharing.syncNeeded)
            if !(owner?.people().isEmpty ?? true) {
                line(SharingCopy.paused, id: AX.Sharing.paused)
            }
            if env.sync != nil {
                Button { router.path.append(.settingsPage(.icloud)) } label: {
                    Text(SharingCopy.openICloudSettings).font(DS.Typo.meta.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.Colour.accent)
                .padding(.horizontal, redesign ? 4 : 16)
                .padding(.bottom, redesign ? 0 : 8)
                .accessibilityIdentifier(AX.Sharing.openICloud)
            }
        } else if owner?.isQuotaPaused == true {
            line(SharingCopy.quotaPaused, id: AX.Sharing.quotaPaused)
        }
        // iCloud has not given an account yet (offline at launch, or still starting): said gently, never "signed out".
        if env.sharedWithMe?.signedOut == true {
            line(SharingCopy.accountNotReady, id: AX.Sharing.accountNotReady)
        }
        if let errorText {
            line(errorText, id: AX.Sharing.error)
        }
    }

    private func line(_ text: String, id: String) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, redesign ? 4 : 16)
            .padding(.bottom, redesign ? 0 : 8)
            .accessibilityIdentifier(id)
            .staticTextOnMac()
    }

    // MARK: People

    @ViewBuilder private func people(_ owner: ShareOwnerCoordinator) -> some View {
        let summaries = owner.index()?.personSummaries() ?? []
        SectionHeader(SharingCopy.peopleHeader).padding(.top, 14).padding(.bottom, 6)
        SettingsCard {
            ForEach(Array(summaries.enumerated()), id: \.element.id) { i, person in
                let status = SharingCopy.personStatus(owner.personStatus(personID: person.id))
                Button { router.path.append(.sharePerson(person.id)) } label: {
                    PersonRow(title: person.label,
                              subtitle: SharingCopy.personSubtitle(recordings: person.recordingCount, tags: person.tagNames),
                              value: status)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Sharing.person(i))
                .accessibilityValue(status)
            }
            Button { isAdding = true } label: {
                ValueRow(systemImage: "person.badge.plus", tint: .neutral, title: SharingCopy.addPersonButton, value: nil,
                         accessory: .none, titleColor: syncOn ? DS.Colour.accent : DS.Colour.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!syncOn)
            .accessibilityIdentifier(AX.Sharing.addPerson)
        }
    }

    // MARK: The redesign (board S-iPhone-Sharing, S-Mac-Sharing)

    /// "People you share with": each person's disc (in their voice's colour when joined to one), name, what they get
    /// and their status, opening the person page; then Add Person…. Same ids and actions as `people(_:)`.
    @ViewBuilder private func listPeople(_ owner: ShareOwnerCoordinator) -> some View {
        let summaries = owner.index()?.personSummaries() ?? []
        let slots = voiceSlots()
        SectionHeading(SharingCopy.peopleHeader, style: .list)
        ListCard {
            ForEach(Array(summaries.enumerated()), id: \.element.id) { i, person in
                let status = SharingCopy.personStatus(owner.personStatus(personID: person.id))
                let slot = owner.person(person.id)?.linkedVoiceProfileID.flatMap { slots[$0] }
                Button { router.path.append(.sharePerson(person.id)) } label: {
                    SettingsListRow(person.label,
                                    subtitle: SharingCopy.personSubtitle(recordings: person.recordingCount,
                                                                         tags: person.tagNames),
                                    value: status, accessory: .chevron) {
                        PersonDisc(initial: SettingsPagesModel.initial(person.label), slot: slot,
                                   diameter: Self.discDiameter)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Sharing.person(i))
                .accessibilityValue(status)
            }
            Button { isAdding = true } label: {
                SettingsListAction(title: SharingCopy.addPersonButton, systemImage: "person.badge.plus",
                                   role: syncOn ? .accent : .disabled)
            }
            .buttonStyle(.plain)
            .disabled(!syncOn)
            .accessibilityIdentifier(AX.Sharing.addPerson)
        }
    }

    /// "Shared with me": each sender's disc and name with Stop Receiving…, then Paste Invite Link…. Same ids, dialog
    /// and actions as `senders(_:)`.
    @ViewBuilder private func listSenders(_ shared: SharedWithMeCoordinator) -> some View {
        let items = shared.senders().map(SharedSenderItem.init)
        SectionHeading(SharingCopy.sharedWithMeHeader, style: .list)
        ListCard {
            ForEach(Array(items.enumerated()), id: \.element.zoneName) { i, sender in
                HStack(spacing: SettingsListMetrics.spacing) {
                    PersonDisc(initial: SettingsPagesModel.initial(sender.shownName), slot: nil,
                               diameter: Self.discDiameter)
                        .accessibilityHidden(true)
                    Text(sender.shownName)
                        .modifier(SettingsListTitleFont())
                        .foregroundStyle(DS.Colour.ink)
                        .accessibilityIdentifier(AX.Sharing.sender(i))
                        .staticTextOnMac()
                    Spacer(minLength: 8)
                    Button(SharingCopy.stopReceivingButton) { leaving = sender }
                        .buttonStyle(.plain)
                        .modifier(SettingsListValueFont())
                        .foregroundStyle(DS.Colour.destructive)
                        .accessibilityIdentifier(AX.Sharing.senderLeave(i))
                }
                .padding(.vertical, SettingsListMetrics.verticalPadding)
                .frame(minHeight: SettingsListMetrics.minHeight)
            }
            Button { isPasting = true } label: {
                SettingsListAction(title: SharingCopy.pasteInviteLink, systemImage: "link")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(AX.Sharing.pasteLink)
        }
        .confirmationDialog(leaving.map { SharingCopy.leaveTitle($0.shownName) } ?? "",
                            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible, presenting: leaving) { sender in
            Button(SharingCopy.stopReceiving, role: .destructive) { leave(shared, sender) }
                .accessibilityIdentifier(AX.Sharing.leaveConfirm)
            Button(SharingCopy.cancel, role: .cancel) {}
        } message: { sender in
            Text(SharingCopy(platform: .current).leaveMessage(sender.shownName))
        }
    }

    #if os(macOS)
    private static let discDiameter: CGFloat = 24
    #else
    private static let discDiameter: CGFloat = 32
    #endif

    /// Each saved voice's colour slot, for the discs of people joined to a voice.
    private func voiceSlots() -> [UUID: Int] {
        let profiles = (try? env.container.mainContext.fetch(FetchDescriptor<VoiceProfile>())) ?? []
        var slots: [UUID: Int] = [:]
        for profile in profiles { slots[profile.id] = profile.colourSlot }
        return slots
    }

    // MARK: Shared with me

    /// The people who share with this account, then Paste Invite Link… (accepting needs no sync switch, so it is
    /// always offered).
    @ViewBuilder private func senders(_ shared: SharedWithMeCoordinator) -> some View {
        let items = shared.senders().map(SharedSenderItem.init)
        SectionHeader(SharingCopy.sharedWithMeHeader).padding(.top, 14).padding(.bottom, 6)
        SettingsCard {
            ForEach(Array(items.enumerated()), id: \.element.zoneName) { i, sender in
                HStack(spacing: 12) {
                    Text(sender.shownName).font(DS.Typo.rowTitle).foregroundStyle(DS.Colour.ink)
                        .accessibilityIdentifier(AX.Sharing.sender(i))
                        .staticTextOnMac()
                    Spacer(minLength: 8)
                    Button(SharingCopy.stopReceivingButton) { leaving = sender }
                        .buttonStyle(.plain)
                        .foregroundStyle(DS.Colour.destructive)
                        .accessibilityIdentifier(AX.Sharing.senderLeave(i))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
            }
            Button { isPasting = true } label: {
                ValueRow(systemImage: "link", tint: .neutral, title: SharingCopy.pasteInviteLink, value: nil,
                         accessory: .none, titleColor: DS.Colour.accent)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(AX.Sharing.pasteLink)
        }
        .confirmationDialog(leaving.map { SharingCopy.leaveTitle($0.shownName) } ?? "",
                            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible, presenting: leaving) { sender in
            Button(SharingCopy.stopReceiving, role: .destructive) { leave(shared, sender) }
                .accessibilityIdentifier(AX.Sharing.leaveConfirm)
            Button(SharingCopy.cancel, role: .cancel) {}
        } message: { sender in
            Text(SharingCopy(platform: .current).leaveMessage(sender.shownName))
        }
    }

    private func leave(_ shared: SharedWithMeCoordinator, _ sender: SharedSenderItem) {
        Task {
            do {
                // A sender that had already gone (withdrawn meanwhile) was not left: no "You stopped…".
                let left = try await shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName)
                errorText = nil
                if left {
                    toast.show(SharingCopy.left(sender.shownName), systemImage: "checkmark", id: AX.Sharing.toast)
                }
            } catch {
                errorText = SharingCopy.couldntLeave
            }
        }
    }

    private var footnote: String {
        let receives = env.sharedWithMe?.hasSenders ?? false
        return receives ? SharingCopy.footnote + "\n\n" + SharingCopy.receivingFootnote : SharingCopy.footnote
    }
}

/// A person row: the label over what they get, and the status on the right. At an accessibility text size the status
/// goes under the rest, as `ValueRow` does, so no column is squeezed into words broken across lines.
private struct PersonRow: View {
    let title: String
    let subtitle: String
    let value: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Typo.rowTitle).foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if stacked {
                    Text(value).font(.callout).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if !stacked {
                Text(value).font(.callout).foregroundStyle(DS.Colour.secondary)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Navigation state the sharing screens share: the person whose invitation starts when their detail opens (Add
/// Person's invite step), and the root's notice after the user stopped receiving from someone in the recipient's
/// lists ("You stopped receiving recordings from Sam."; shown at the root, since the list it came from may close when
/// its last sender goes).
@MainActor @Observable final class SharingNavigation {
    static let shared = SharingNavigation()
    var inviteOnOpen: UUID?
    private(set) var leftNotice: String?

    /// The Mac's in-place notice: the copy withdrawn while its transcript was in the detail column, its sender, and
    /// the words. Shown while the sidebar is still that sender and no other copy is chosen; cleared when either moves.
    var withdrawnHere: WithdrawnHere?
    /// The Mac's main window is open (its root appeared and has not gone): it asks about held removals; while it is
    /// closed the Settings window asks instead (`HeldRemovalsPrompt`).
    var mainWindowShown = false

    struct WithdrawnHere: Equatable {
        let key: String
        let ownerKey: String?
        let text: String
    }

    func showLeft(_ name: String) {
        show(SharingCopy.left(name))
    }

    /// A withdrawal of a copy that was on screen (`sharing-ui.md` "Withdrawn"), in the same toast as the user's own
    /// Stop Receiving.
    func showWithdrawn(_ text: String) {
        show(text)
    }

    private func show(_ text: String) {
        leftNotice = nil
        Task {
            await Task.yield()
            leftNotice = text
        }
    }
}

// MARK: - The person detail

/// One person (`sharing-ui.md` "Owner screens"; board S-iPhone-Person, restyled in tranche 3c in the redesign's list
/// look on both apps): a card with "Your name as Sam sees it" and the person's status, the status line; a card with
/// Invite Sam… / Manage Invitation… (through `ShareInvite.presenter`) and Copy Invite Link once anyone is invited, with
/// "The link works only for the people you invited."; "Tags" and "Recordings", each rule a row with its level under
/// its name and a level menu (tags first, then recordings by date; lowering or stopping asks first); and Stop Sharing
/// with Sam… in red, alone in a card (asks, then `stopSharing`, then back).
struct SharePersonDetailView: View {
    let personID: UUID
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var senderName = ""
    /// The name the field last took from the store: only an edit away from it is ever saved
    /// (`ShareNameInput.senderNameSave`).
    @State private var loadedName = ""
    @State private var isPreparing = false
    @State private var errorText: String?
    @State private var confirmingStop = false
    @State private var lowering: Lowering?
    @State private var toast = SettingsToast()
    @FocusState private var nameFocused: Bool

    /// A level change that takes something away, waiting for the owner to confirm: what to apply and what to ask.
    struct Lowering: Identifiable {
        let target: ShareTarget
        let to: ShareLevel?
        let prompt: ShareLevelPrompt
        var id: String { "\(target.id)-\(to?.rawValue ?? "none")" }
    }

    private var syncOn: Bool { env.sync != nil && env.settings.syncEnabled }

    var body: some View {
        Group {
            if let owner = env.sync?.sharing, let person = owner.person(personID) {
                content(owner, person: person)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .fakeInviteSheet()
    }

    private func content(_ owner: ShareOwnerCoordinator, person: SharePerson) -> some View {
        let name = person.label
        let status = owner.personStatus(personID: personID)
        let zone = owner.ownedZone(personID: personID)
        let participants = OwnedShareParticipants.read(zone?.participantsData)
        let index = owner.index()
        let changedOutside = zone?.problem == .changedOutside
        let hasLink = status != .notInvited && participants?.url != nil
        return ScrollView {
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                ListCard {
                    nameRow(owner, name: name)
                    SettingsListRow(name, value: SharingCopy.personStatus(status))
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.status)
                        .accessibilityValue(SharingCopy.personStatus(status))
                }
                if let text = statusLine(status, name: name, zone: zone) {
                    ListFootnote(text)
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.statusLine)
                        .staticTextOnMac()
                }
                ListCard {
                    inviteRow(owner, name: name, status: status, changedOutside: changedOutside)
                    if hasLink, let url = participants?.url {
                        Button {
                            Pasteboard.copy(url.absoluteString)
                            toast.show(SharingCopy.linkCopied, systemImage: "link", id: AX.Sharing.toast)
                        } label: {
                            SettingsListAction(title: SharingCopy.copyInviteLink)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.copyLink)
                    }
                }
                if hasLink {
                    ListFootnote(SharingCopy.linkNote)
                }
                if let errorText {
                    Text(errorText)
                        .modifier(SettingsListSubtitleFont())
                        .foregroundStyle(DS.Colour.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.error)
                        .staticTextOnMac()
                }
                if let index { rules(owner, index: index, name: name) }
                ListCard {
                    Button { confirmingStop = true } label: {
                        SettingsListAction(title: SharingCopy.stopSharingWith(name), role: .destructive)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Sharing.PersonDetail.stopSharing)
                    // On the button itself, so the iPhone's popover points at it (not at the row above).
                    .confirmationDialog(SharingCopy.stopSharingTitle(name), isPresented: $confirmingStop,
                                        titleVisibility: .visible) {
                        Button(SharingCopy.stopSharing, role: .destructive) { stop(owner) }
                            .accessibilityIdentifier(AX.Sharing.PersonDetail.stopSharingConfirm)
                        Button(SharingCopy.cancel, role: .cancel) {}
                    } message: {
                        Text(SharingCopy.stopSharingMessage(name))
                    }
                }
                .padding(.top, 10)
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Sharing.PersonDetail.screen)
        .navigationTitle(name)
        .inlineNavigationTitle()
        .screenBackground()
        .toast(toast.text, systemImage: toast.icon, id: AX.Sharing.toast)
        .onDisappear { saveSenderName(owner) }
        // A name changed on another device (or by this detail's save) replaces the field unless it holds an edit.
        .onChange(of: person.senderName) { _, stored in
            senderName = ShareNameInput.fieldAfterStoredChange(field: senderName, loaded: loadedName, stored: stored)
            loadedName = stored
        }
        .onAppear {
            senderName = person.senderName
            loadedName = person.senderName
            if SharingNavigation.shared.inviteOnOpen == personID {
                SharingNavigation.shared.inviteOnOpen = nil
                invite(owner, name: name)
            }
        }
    }

    /// "Your name as Sam sees it" with the name in a field at the right, in secondary (board S-iPhone-Person).
    private func nameRow(_ owner: ShareOwnerCoordinator, name: String) -> some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            Text(SharingCopy.yourNameAs(name))
                .modifier(SettingsListTitleFont())
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            TextField(SharingCopy.yourName, text: $senderName)
                .modifier(SettingsListTitleFont())
                .foregroundStyle(DS.Colour.secondary)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .focused($nameFocused)
                .onSubmit { saveSenderName(owner) }
                // Saved also when the field loses focus (Back, another tab, another field), not only on Return.
                .onChange(of: nameFocused) { _, focused in if !focused { saveSenderName(owner) } }
                .accessibilityIdentifier(AX.Sharing.PersonDetail.senderName)
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
    }

    // MARK: Invite

    /// "Invite Sam…" before anyone is invited, then "Manage Invitation…" (`SharingCopy.inviteButton`), or "Preparing
    /// invitation…" while the share is made. Disabled with sync off.
    @ViewBuilder
    private func inviteRow(_ owner: ShareOwnerCoordinator, name: String, status: SharePersonStatus,
                           changedOutside: Bool) -> some View {
        if isPreparing {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(SharingCopy.preparingInvitation)
                    .modifier(SettingsListTitleFont())
                    .foregroundStyle(DS.Colour.secondary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, SettingsListMetrics.verticalPadding)
            .frame(minHeight: SettingsListMetrics.minHeight)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Sharing.PersonDetail.preparing)
        } else {
            Button { invite(owner, name: name) } label: {
                SettingsListAction(title: SharingCopy.inviteButton(name, status: status, changedOutside: changedOutside),
                                   role: syncOn ? .accent : .disabled)
            }
            .buttonStyle(.plain)
            .disabled(!syncOn)
            .accessibilityIdentifier(changedOutside ? AX.Sharing.PersonDetail.manage : AX.Sharing.PersonDetail.invite)
        }
    }

    private func invite(_ owner: ShareOwnerCoordinator, name: String) {
        guard syncOn, !isPreparing else { return }
        isPreparing = true
        errorText = nil
        Task {
            defer { isPreparing = false }
            let handle: SystemShareHandle?
            do { handle = try await owner.prepareInvite(personID: personID) } catch { handle = nil }
            guard let handle else {
                errorText = SharingCopy.inviteFailed
                return
            }
            isPreparing = false
            let outcome = await ShareInvite.presenter.present(handle, personName: name)
            owner.inviteFinished(personID: personID, outcome: outcome)
            if outcome == .failed {
                errorText = DevicePlatform.current == .mac ? SharingCopy.inviteOnIPhone(name) : SharingCopy.inviteFailed
            }
        }
    }

    private func statusLine(_ status: SharePersonStatus, name: String, zone: OwnedZone?) -> String? {
        if zone?.problem == .changedOutside { return SharingCopy.changedOutside(name) }
        switch status {
        case .notInvited: return SharingCopy.inviteLine(name)
        case .invited: return SharingCopy.waitingLine(name)
        case .accepted, .paused: return nil
        }
    }

    // MARK: Rules

    @ViewBuilder private func rules(_ owner: ShareOwnerCoordinator, index: SharingIndex, name: String) -> some View {
        let targets = index.targets(personID: personID)
        let recordings = recordingRows(targets.recordings.map(\.id))
        let rows: [(target: ShareTarget, title: String, level: ShareLevel)] =
            targets.tags.map { (.tag($0.tag.id), $0.tag.name, $0.level) }
            + targets.recordings.compactMap { t in
                recordings[t.id].map { (.recording(t.id), $0.title, t.level) }
            }.sorted { (recordings[$0.target.id]?.date ?? .distantPast) > (recordings[$1.target.id]?.date ?? .distantPast) }
        let tagCount = targets.tags.count
        if tagCount > 0 {
            SectionHeading(SharingCopy.tagsHeader, style: .list)
            ListCard {
                ForEach(Array(rows.prefix(tagCount).enumerated()), id: \.offset) { i, row in
                    levelRow(owner, i: i, target: row.target, title: row.title, level: row.level, name: name)
                }
            }
        }
        if rows.count > tagCount {
            SectionHeading(SharingCopy.recordingsHeader, style: .list)
            ListCard {
                ForEach(Array(rows.dropFirst(tagCount).enumerated()), id: \.offset) { j, row in
                    levelRow(owner, i: tagCount + j, target: row.target, title: row.title, level: row.level, name: name)
                }
            }
        }
    }

    private func levelRow(_ owner: ShareOwnerCoordinator, i: Int, target: ShareTarget, title: String,
                          level: ShareLevel, name: String) -> some View {
        Menu {
            ForEach([ShareLevel?.none] + ShareLevel.allCases.reversed().map { Optional($0) }, id: \.self) { option in
                Button {
                    choose(owner, target: target, title: title, from: level, to: option, name: name)
                } label: {
                    if option == level {
                        Label(SharingCopy.level(option), systemImage: "checkmark")
                    } else {
                        Text(SharingCopy.level(option))
                    }
                }
                .accessibilityIdentifier(AX.Sharing.level(option?.rawValue ?? "none"))
            }
        } label: {
            // The board's row: the name, its level under it, up-and-down chevrons for the menu.
            SettingsListRow(title, subtitle: SharingCopy.level(level), accessory: .menu)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .disabled(!syncOn)
        .accessibilityIdentifier(AX.Sharing.PersonDetail.item(i))
        .accessibilityValue(SharingCopy.level(level))
        // Asked from the row whose menu chose the lower level, so the iPhone's popover points at that row.
        .confirmationDialog(lowering?.prompt.title ?? "",
                            isPresented: Binding(get: { lowering?.target == target },
                                                 set: { if !$0, lowering?.target == target { lowering = nil } }),
                            titleVisibility: .visible, presenting: lowering) { l in
            Button(l.prompt.confirm, role: .destructive) {
                apply(owner, target: l.target, level: l.to)
            }
            .accessibilityIdentifier(AX.Sharing.PersonDetail.lowerConfirm)
            Button(SharingCopy.cancel, role: .cancel) {}
        } message: { l in
            Text(l.prompt.message)
        }
    }

    /// A change that takes nothing away from the person applies at once; one that does asks first, saying what the
    /// person really loses (`ShareLevelPrompt`, from their effective levels before and after, read now: another rule
    /// may keep what this one gave). A lowering whose effect cannot be read (the index read failed) changes nothing.
    private func choose(_ owner: ShareOwnerCoordinator, target: ShareTarget, title: String, from: ShareLevel,
                        to: ShareLevel?, name: String) {
        guard to != from else { return }
        // From the rule as the store holds it now (`from` is what the menu showed, and may be stale).
        switch ShareLevelPrompt.decide(index: owner.freshIndex(), personID: personID, name: name, target: target,
                                       title: title, to: to) {
        case .apply: apply(owner, target: target, level: to)
        case .ask(let prompt): lowering = Lowering(target: target, to: to, prompt: prompt)
        case .refuse: errorText = SharingCopy.couldntChangeLevel
        }
    }

    private func apply(_ owner: ShareOwnerCoordinator, target: ShareTarget, level: ShareLevel?) {
        do {
            try owner.setShare(personID: personID, target: target, level: level)
            errorText = nil
        } catch {
            errorText = SharingCopy.couldntChangeLevel
        }
    }

    /// The recordings a person's rules name: title and date.
    private func recordingRows(_ ids: [UUID]) -> [UUID: (title: String, date: Date)] {
        let wanted = Set(ids)
        guard !wanted.isEmpty else { return [:] }
        let list = Array(wanted)
        let named = (try? env.container.mainContext.fetch(FetchDescriptor<Recording>(predicate: #Predicate {
            list.contains($0.id)
        }))) ?? []
        var out: [UUID: (title: String, date: Date)] = [:]
        for r in named { out[r.id] = (r.displayTitle, r.createdAt) }
        return out
    }

    // MARK: Name and stopping

    /// Saves "Your name as Sam sees it" when the user edited it: on Return, when the field loses focus and when the
    /// detail closes. A field still showing the name it was loaded with writes nothing, so it never puts back a name
    /// changed on another device. An emptied field goes back to the saved name (a sender name is never empty); one
    /// over 40 characters says so and keeps the saved name.
    private func saveSenderName(_ owner: ShareOwnerCoordinator) {
        guard let stored = owner.person(personID)?.senderName else { return }
        switch ShareNameInput.senderNameSave(field: senderName, loaded: loadedName, stored: stored) {
        case .nothing:
            return
        case .revert(let name):
            senderName = name
            loadedName = name
            errorText = nil
        case .tooLong:
            errorText = SharingCopy.nameTooLong(LibraryStore.maxShareNameLength)
        case .save(let name):
            do {
                try owner.setSenderName(personID: personID, name)
                let saved = owner.person(personID)?.senderName ?? name
                senderName = saved
                loadedName = saved
                errorText = nil
            } catch {
                errorText = SharingCopy.couldntSaveName
            }
        }
    }

    private func stop(_ owner: ShareOwnerCoordinator) {
        Task {
            do {
                try await owner.stopSharing(personID: personID)
                dismiss()
            } catch {
                errorText = SharingCopy.couldntStopSharing
            }
        }
    }
}
