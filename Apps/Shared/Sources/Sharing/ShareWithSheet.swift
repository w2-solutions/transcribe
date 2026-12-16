import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What a share sheet is for: a recording or a tag, and its name as the title shows it ("Weekly sync", "💼 Work").
struct ShareRequest: Identifiable, Equatable {
    let target: ShareTarget
    let title: String
    var id: UUID { target.id }
}

extension View {
    /// The share sheet for `request` (`sharing-ui.md` "Share sheet"; with the redesign's home, `contact-sharing.md`
    /// "The share sheet"): an iPhone sheet with detents, a Mac sheet. `onOpenICloud` replaces the sheet's own Open
    /// iCloud Settings route when the presenter is itself a sheet (the tag picker): it closes itself first, so the
    /// iCloud page is not pushed under it. The new sheet's toast ("Shared with Sam", "Sharing updated") shows here, over
    /// the presenter, once the sheet has closed.
    func shareWithSheet(_ request: Binding<ShareRequest?>, onOpenICloud: (() -> Void)? = nil) -> some View {
        modifier(ShareSheetPresenter(request: request, onOpenICloud: onOpenICloud))
    }
}

/// Presents `ShareWithSheet` and shows its toast over the presenter after it closes.
private struct ShareSheetPresenter: ViewModifier {
    @Binding var request: ShareRequest?
    let onOpenICloud: (() -> Void)?
    @State private var toast: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $request) { r in
                ShareWithSheet(request: r, onOpenICloud: onOpenICloud, onShared: { text in show(text) })
            }
            .toast(toast, systemImage: "checkmark", id: AX.Share.toast)
    }

    /// The same words twice in a row still show (the toast shows on a change of its text).
    private func show(_ text: String) {
        toast = nil
        Task { @MainActor in
            await Task.yield()
            toast = text
        }
    }
}

/// The share sheet: the redesign's (`ShareSheetView`: one "They get" level, people to tick, one Share button;
/// `contact-sharing.md`) under the new home (`AppEnvironment.usesNewHome`, both apps, decision 6), else the old one
/// (`LegacyShareWithSheet`: a level menu per person), which `SharingFlowTests` and `MacSharingTests` pin until the swap
/// (tranche 3.1) removes it and this switch.
struct ShareWithSheet: View {
    let request: ShareRequest
    /// Open iCloud Settings when the presenter routes it (a sheet itself); nil: this sheet closes and pushes the page.
    var onOpenICloud: (() -> Void)? = nil
    /// The new sheet shared or changed something and closed: the toast's words ("Shared with Sam", "Sharing updated").
    var onShared: ((String) -> Void)? = nil
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if env.usesNewHome {
            ShareSheetView(request: request, onOpenICloud: onOpenICloud, onShared: onShared)
        } else {
            LegacyShareWithSheet(request: request, onOpenICloud: onOpenICloud)
        }
    }
}

/// The old share sheet, shown with the old root until the swap (tranche 3.1). Share with… (`sharing-ui.md` "Share
/// sheet"): one row per person with a level menu (Not shared and the three
/// levels), for a recording the tags that share it too ("Also shared through 💼 Work: …", "Still shared through 💼
/// Work."), the copy's status line, Invite for a person not invited yet, and Add Person… at the foot. A level that takes
/// nothing away applies at once; one that does asks first (`ShareLevelPrompt`, from the person's effective levels, read
/// when the level is picked); one whose effect cannot be read is refused. A person added here gets "Transcript and
/// summary" for this target, then the invitation; nothing is sent before an invite. With sync off the menus, Invite
/// and Add Person… are disabled under the sync-needed line and Open iCloud Settings (the entries that open the sheet
/// stay enabled, so it says why and still shows who has what: `sharing-ui-status.md`).
struct LegacyShareWithSheet: View {
    let request: ShareRequest
    /// Open iCloud Settings when the presenter routes it (a sheet itself); nil: this sheet closes and pushes the page.
    var onOpenICloud: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false
    /// A person made by Add Person here: their invitation starts once that sheet has gone.
    @State private var pendingInvite: UUID?
    @State private var inviting: UUID?
    @State private var lowering: Lowering?
    @State private var errorText: String?

    /// A level change that takes something away, waiting for the owner to confirm.
    struct Lowering: Identifiable {
        let personID: UUID
        let to: ShareLevel?
        let prompt: ShareLevelPrompt
        var id: String { "\(personID.uuidString)-\(to?.rawValue ?? "none")" }
    }

    private var syncOn: Bool { env.sync != nil && env.settings.syncEnabled }

    var body: some View {
        NavigationStack {
            Group {
                if let owner = env.sync?.sharing {
                    content(owner)
                } else {
                    Color.clear
                }
            }
            .navigationTitle(SharingCopy.shareTitle(request.title))
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(SharingCopy.done) { dismiss() }
                        .accessibilityIdentifier(AX.Sharing.sheetDone)
                }
            }
            .fakeInviteSheet()
            .macSheetIdentifier(AX.Sharing.sheet)
        }
        .accessibilityIdentifier(AX.Sharing.sheet)
        .sheetSizing(minWidth: 420, minHeight: 480)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $isAdding, onDismiss: startPendingInvite) {
            if let owner = env.sync?.sharing {
                AddPersonForm(owner: owner) { id in added(owner, id) }
            }
        }
    }

    // MARK: Content

    private func content(_ owner: ShareOwnerCoordinator) -> some View {
        let index = owner.index()
        let people = index?.people ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !syncOn { syncNeeded }
                if let errorText {
                    Text(errorText)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16).padding(.bottom, 8)
                        .accessibilityIdentifier(AX.Sharing.sheetError)
                        .staticTextOnMac()
                }
                SettingsCard {
                    if let index {
                        ForEach(Array(people.enumerated()), id: \.element.id) { i, person in
                            personRow(owner, index: index, i: i, person: person)
                        }
                    }
                    Button { isAdding = true } label: {
                        ValueRow(systemImage: "person.badge.plus", tint: .neutral, title: SharingCopy.addPersonButton,
                                 value: nil, accessory: .none,
                                 titleColor: syncOn ? DS.Colour.accent : DS.Colour.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(!syncOn)
                    .accessibilityIdentifier(AX.Sharing.sheetAddPerson)
                }
                SettingsFootnote(SharingCopy.audioNote)
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .screenBackground()
    }

    private var syncNeeded: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SharingCopy.syncNeeded)
                .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Sharing.sheetSyncNeeded)
                .staticTextOnMac()
            if env.sync != nil {
                Button {
                    dismiss()
                    if let onOpenICloud { onOpenICloud() } else { router.path.append(.settingsPage(.icloud)) }
                } label: {
                    Text(SharingCopy.openICloudSettings).font(DS.Typo.meta.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.Colour.accent)
                .accessibilityIdentifier(AX.Sharing.sheetOpenICloud)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    // MARK: A person

    /// The level of the person's rules on this target (nil: Not shared), and for a recording the badge that also
    /// names the tags sharing it and the effective level.
    private func levels(_ index: SharingIndex, personID: UUID) -> (rule: ShareLevel?, badge: ShareBadge?) {
        switch request.target {
        case .recording(let id):
            let badge = index.badges(recordingID: id).first { $0.personID == personID }
            return (badge?.direct, badge)
        case .tag(let id):
            return (index.tagBadges()[id]?.first { $0.personID == personID }?.level, nil)
        }
    }

    @ViewBuilder
    private func personRow(_ owner: ShareOwnerCoordinator, index: SharingIndex, i: Int,
                           person: SharingIndex.Person) -> some View {
        let (rule, badge) = levels(index, personID: person.id)
        let status = owner.personStatus(personID: person.id)
        VStack(alignment: .leading, spacing: 0) {
            levelMenu(owner, i: i, person: person, rule: rule)
            VStack(alignment: .leading, spacing: 4) {
                if let via = viaText(badge) {
                    Text(via)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.Sharing.sheetPersonVia(i))
                        .staticTextOnMac()
                }
                if let line = statusLine(owner, person: person, rule: rule, badge: badge) {
                    Text(line)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.Sharing.sheetPersonStatus(i))
                        .staticTextOnMac()
                }
                if status == .notInvited {
                    if inviting == person.id {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(SharingCopy.preparingInvitation).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                        }
                    } else {
                        Button(SharingCopy.invite(person.label)) { invite(owner, personID: person.id, name: person.label) }
                            .buttonStyle(.plain)
                            .font(DS.Typo.meta.weight(.semibold))
                            .foregroundStyle(syncOn ? DS.Colour.accent : DS.Colour.secondary)
                            .disabled(!syncOn || inviting != nil)
                            .accessibilityIdentifier(AX.Sharing.sheetPersonInvite(i))
                    }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 16)
            .padding(.bottom, 8)
        }
        .macStateProbe(AX.Sharing.sheetPersonState(i), value: SharingCopy.level(rule))
    }

    private func levelMenu(_ owner: ShareOwnerCoordinator, i: Int, person: SharingIndex.Person,
                           rule: ShareLevel?) -> some View {
        Menu {
            ForEach([ShareLevel?.none] + ShareLevel.allCases.reversed().map { Optional($0) }, id: \.self) { option in
                Button {
                    choose(owner, person: person, shown: rule, to: option)
                } label: {
                    if option == rule {
                        Label(SharingCopy.level(option), systemImage: "checkmark")
                    } else {
                        Text(SharingCopy.level(option))
                    }
                }
                .accessibilityIdentifier(AX.Sharing.level(option?.rawValue ?? "none"))
            }
        } label: {
            ValueRow(systemImage: "person.crop.circle", tint: .neutral, title: person.label,
                     value: SharingCopy.level(rule), accessory: .menu)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .disabled(!syncOn)
        .accessibilityIdentifier(AX.Sharing.sheetPerson(i))
        .accessibilityLabelOnMac(person.label)
        .accessibilityValue(SharingCopy.level(rule))
        // Asked from the person's own row, so the iPhone's popover points at that row.
        .confirmationDialog(lowering?.prompt.title ?? "",
                            isPresented: Binding(get: { lowering?.personID == person.id },
                                                 set: { if !$0, lowering?.personID == person.id { lowering = nil } }),
                            titleVisibility: .visible, presenting: lowering) { l in
            Button(l.prompt.confirm, role: .destructive) { apply(owner, personID: l.personID, level: l.to) }
                .accessibilityIdentifier(AX.Sharing.unshareConfirm)
            Button(SharingCopy.cancel, role: .cancel) {}
        } message: { l in
            Text(l.prompt.message)
        }
    }

    /// For a recording: the tags that share it with the person too. With a rule on the recording itself, "Also shared
    /// through 💼 Work: Transcript and summary"; with none, "Still shared through 💼 Work.".
    private func viaText(_ badge: ShareBadge?) -> String? {
        guard let badge, !badge.via.isEmpty else { return nil }
        let lines = badge.via.map { v in
            badge.direct == nil ? SharingCopy.stillThrough(v.tagName) : SharingCopy.alsoThrough(v.tagName, v.level)
        }
        return lines.joined(separator: "\n")
    }

    /// The copy's status (`ShareCopyState`) for a shared recording; otherwise (a tag, or a recording not shared with
    /// the person) only what holds for the person as a whole (not invited, waiting, paused), since each recording's
    /// copy has its own.
    private func statusLine(_ owner: ShareOwnerCoordinator, person: SharingIndex.Person, rule: ShareLevel?,
                            badge: ShareBadge?) -> String? {
        let copy = SharingCopy(platform: .current)
        if case .recording(let id) = request.target, let level = badge?.level {
            return owner.copyState(recordingID: id, personID: person.id, level: level)?.line(name: person.label, copy: copy)
        }
        guard let state = ShareCopyState.make(status: owner.personStatus(personID: person.id),
                                              quotaPaused: owner.isQuotaPaused(personID: person.id),
                                              level: rule ?? .summary, hasCopy: true, hasAudio: true),
              state != .sent else { return nil }
        return state.line(name: person.label, copy: copy)
    }

    // MARK: Actions

    /// A change that takes nothing away from the person applies at once; one that does asks first, saying what they
    /// really lose; one whose effect cannot be read changes nothing. Decided from the rule as the store holds it now,
    /// not the level the menu showed (`shown`): a rule added or raised on another device or in another window since
    /// the menu was drawn is lowered only after asking.
    private func choose(_ owner: ShareOwnerCoordinator, person: SharingIndex.Person, shown: ShareLevel?,
                        to: ShareLevel?) {
        guard to != shown else { return }
        switch ShareLevelPrompt.decide(index: owner.freshIndex(), personID: person.id, name: person.label,
                                       target: request.target, title: request.title, to: to) {
        case .apply: apply(owner, personID: person.id, level: to)
        case .ask(let prompt): lowering = Lowering(personID: person.id, to: to, prompt: prompt)
        case .refuse: errorText = SharingCopy.couldntChangeLevel
        }
    }

    private func apply(_ owner: ShareOwnerCoordinator, personID: UUID, level: ShareLevel?) {
        do {
            try owner.setShare(personID: personID, target: request.target, level: level)
            errorText = nil
        } catch {
            errorText = SharingCopy.couldntChangeLevel
        }
    }

    /// Add Person made someone here: they get the default level for this target, then their invitation (once the
    /// Add Person sheet has gone, so the invitation's own sheet can show).
    private func added(_ owner: ShareOwnerCoordinator, _ id: UUID) {
        do {
            try owner.setShare(personID: id, target: request.target, level: SharingCopy.defaultLevel)
        } catch {
            errorText = SharingCopy.couldntChangeLevel
        }
        pendingInvite = id
    }

    private func startPendingInvite() {
        guard let id = pendingInvite, let owner = env.sync?.sharing else { return }
        pendingInvite = nil
        invite(owner, personID: id, name: owner.person(id)?.label ?? "")
    }

    private func invite(_ owner: ShareOwnerCoordinator, personID: UUID, name: String) {
        guard syncOn, inviting == nil else { return }
        inviting = personID
        errorText = nil
        Task {
            defer { inviting = nil }
            let handle: SystemShareHandle?
            do { handle = try await owner.prepareInvite(personID: personID) } catch { handle = nil }
            guard let handle else {
                errorText = SharingCopy.inviteFailed
                return
            }
            inviting = nil
            let outcome = await ShareInvite.presenter.present(handle, personName: name)
            owner.inviteFinished(personID: personID, outcome: outcome)
            if outcome == .failed {
                errorText = DevicePlatform.current == .mac ? SharingCopy.inviteOnIPhone(name) : SharingCopy.inviteFailed
            }
        }
    }
}
