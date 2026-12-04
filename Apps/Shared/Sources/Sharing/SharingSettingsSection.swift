import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Sharing (`sharing-ui.md` "Owner screens"): the people the owner shares with (label, what they get, and
/// their status), Add Person…, the people who share with this account (each with Stop Receiving…), and the footnotes.
/// The iPhone's page (`settings:sharing`) and the Mac's Sharing tab. Paste Invite Link… comes with accepting (M24).
///
/// Sharing needs Sync with iCloud on: with it off the sync-needed line and Open iCloud Settings show, Add Person… is
/// disabled and the people read "Paused" (with the paused line); Stop Sharing with a person still works.
struct SharingSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var isAdding = false
    @State private var leaving: SharedSenderItem?
    @State private var toast = SettingsToast()
    @State private var errorText: String?

    private var syncOn: Bool { env.sync != nil && env.settings.syncEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(SharingCopy.settingsTitle)
            statusLines
            if let owner = env.sync?.sharing { people(owner) }
            if let shared = env.sharedWithMe { senders(shared) }
            SettingsFootnote(footnote)
                .accessibilityIdentifier(AX.Sharing.footnote)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Sharing.section)
        .toast(toast.text, systemImage: toast.icon, id: AX.Sharing.toast)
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
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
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
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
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

    // MARK: Shared with me

    @ViewBuilder private func senders(_ shared: SharedWithMeCoordinator) -> some View {
        let items = shared.senders().map(SharedSenderItem.init)
        if !items.isEmpty {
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
            }
            .confirmationDialog(leaving.map { SharingCopy(platform: .current).leaveMessage($0.shownName) } ?? "",
                                isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                                titleVisibility: .visible, presenting: leaving) { sender in
                Button(SharingCopy.stopReceiving, role: .destructive) { leave(shared, sender) }
                    .accessibilityIdentifier(AX.Sharing.leaveConfirm)
                Button(SharingCopy.cancel, role: .cancel) {}
            }
        }
    }

    private func leave(_ shared: SharedWithMeCoordinator, _ sender: SharedSenderItem) {
        Task {
            do {
                try await shared.leave(ownerKey: sender.ownerKey, zoneName: sender.zoneName)
                errorText = nil
                toast.show(SharingCopy.left(sender.shownName), systemImage: "checkmark", id: AX.Sharing.toast)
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

/// A person row: the label over what they get, and the status on the right.
private struct PersonRow: View {
    let title: String
    let subtitle: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Typo.rowTitle).foregroundStyle(DS.Colour.ink)
                Text(subtitle).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
            }
            Spacer(minLength: 8)
            Text(value).font(.callout).foregroundStyle(DS.Colour.secondary)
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
/// Person's invite step).
@MainActor @Observable final class SharingNavigation {
    static let shared = SharingNavigation()
    var inviteOnOpen: UUID?
}

// MARK: - The person detail

/// One person (`sharing-ui.md` "Owner screens"): "Your name as Sam sees it", the status and its line, Invite Sam… /
/// Send Invite Again… (through `ShareInvite.presenter`), Copy Invite Link once anyone is invited, each rule with a
/// level menu (tags first, then recordings by date; lowering or stopping asks first), and Stop Sharing with Sam…
/// (asks, then `stopSharing`, then back).
struct SharePersonDetailView: View {
    let personID: UUID
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var senderName = ""
    @State private var isPreparing = false
    @State private var errorText: String?
    @State private var confirmingStop = false
    @State private var lowering: Lowering?
    @State private var toast = SettingsToast()

    struct Lowering: Identifiable {
        let target: ShareTarget
        let title: String
        let from: ShareLevel
        let to: ShareLevel?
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
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsCard {
                    HStack(spacing: 12) {
                        Text(SharingCopy.yourNameAs(name)).font(DS.Typo.rowTitle).foregroundStyle(DS.Colour.ink)
                        Spacer(minLength: 8)
                        TextField(SharingCopy.yourName, text: $senderName)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            .onSubmit { saveSenderName(owner) }
                            .accessibilityIdentifier(AX.Sharing.PersonDetail.senderName)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    ValueRow(systemImage: "person.crop.circle", tint: .neutral, title: name,
                             value: SharingCopy.personStatus(status), accessory: .none)
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.status)
                        .accessibilityValue(SharingCopy.personStatus(status))
                }
                .padding(.top, 12)
                if let text = statusLine(status, name: name, zone: zone) {
                    Text(text)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16).padding(.top, 6)
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.statusLine)
                        .staticTextOnMac()
                }
                SettingsCard {
                    inviteRow(owner, name: name, status: status, changedOutside: zone?.problem == .changedOutside)
                    if status != .notInvited, let url = participants?.url {
                        Button {
                            Pasteboard.copy(url.absoluteString)
                            toast.show(SharingCopy.linkCopied, systemImage: "link", id: AX.Sharing.toast)
                        } label: {
                            ValueRow(systemImage: "link", tint: .neutral, title: SharingCopy.copyInviteLink, value: nil,
                                     accessory: .none)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.copyLink)
                    }
                }
                .padding(.top, 14)
                if status != .notInvited, participants?.url != nil {
                    SettingsFootnote(SharingCopy.linkNote)
                }
                if let errorText {
                    Text(errorText)
                        .font(DS.Typo.meta).foregroundStyle(DS.Colour.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16).padding(.top, 6)
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.error)
                        .staticTextOnMac()
                }
                if let index { rules(owner, index: index, name: name) }
                SettingsCard {
                    Button { confirmingStop = true } label: {
                        ValueRow(systemImage: "person.crop.circle.badge.xmark", tint: .neutral,
                                 title: SharingCopy.stopSharingWith(name), value: nil, accessory: .none,
                                 titleColor: DS.Colour.destructive)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Sharing.PersonDetail.stopSharing)
                }
                .padding(.top, 20)
                .confirmationDialog(SharingCopy.stopSharingTitle(name), isPresented: $confirmingStop,
                                    titleVisibility: .visible) {
                    Button(SharingCopy.stopSharing, role: .destructive) { stop(owner) }
                        .accessibilityIdentifier(AX.Sharing.PersonDetail.stopSharingConfirm)
                    Button(SharingCopy.cancel, role: .cancel) {}
                } message: {
                    Text(SharingCopy.stopSharingMessage(name))
                }
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Sharing.PersonDetail.screen)
        .navigationTitle(name)
        .inlineNavigationTitle()
        .screenBackground()
        .toast(toast.text, systemImage: toast.icon, id: AX.Sharing.toast)
        .confirmationDialog(lowering.map { $0.to == nil ? SharingCopy.unshareTitle($0.title, name) : SharingCopy.shareLessTitle(name) } ?? "",
                            isPresented: Binding(get: { lowering != nil }, set: { if !$0 { lowering = nil } }),
                            titleVisibility: .visible, presenting: lowering) { l in
            Button(l.to == nil ? SharingCopy.stopSharing : SharingCopy.shareLess, role: .destructive) {
                apply(owner, target: l.target, level: l.to)
            }
            .accessibilityIdentifier(AX.Sharing.PersonDetail.lowerConfirm)
            Button(SharingCopy.cancel, role: .cancel) {}
        } message: { l in
            Text(lowerMessage(l, name: name, index: index))
        }
        .onAppear {
            senderName = person.senderName
            if SharingNavigation.shared.inviteOnOpen == personID {
                SharingNavigation.shared.inviteOnOpen = nil
                invite(owner, name: name)
            }
        }
    }

    // MARK: Invite

    @ViewBuilder
    private func inviteRow(_ owner: ShareOwnerCoordinator, name: String, status: SharePersonStatus,
                           changedOutside: Bool) -> some View {
        if isPreparing {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(SharingCopy.preparingInvitation).font(DS.Typo.rowTitle).foregroundStyle(DS.Colour.secondary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Sharing.PersonDetail.preparing)
        } else {
            let title = changedOutside ? SharingCopy.manageInvitation
                : status == .notInvited ? SharingCopy.invite(name) : SharingCopy.sendInviteAgain
            Button { invite(owner, name: name) } label: {
                ValueRow(systemImage: "paperplane", tint: .accent, title: title, value: nil, accessory: .none,
                         titleColor: syncOn ? DS.Colour.accent : DS.Colour.secondary)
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
            SectionHeader(SharingCopy.tagsHeader).padding(.top, 14).padding(.bottom, 6)
            SettingsCard {
                ForEach(Array(rows.prefix(tagCount).enumerated()), id: \.offset) { i, row in
                    levelRow(owner, i: i, target: row.target, title: row.title, level: row.level)
                }
            }
        }
        if rows.count > tagCount {
            SectionHeader(SharingCopy.recordingsHeader).padding(.top, 14).padding(.bottom, 6)
            SettingsCard {
                ForEach(Array(rows.dropFirst(tagCount).enumerated()), id: \.offset) { j, row in
                    levelRow(owner, i: tagCount + j, target: row.target, title: row.title, level: row.level)
                }
            }
        }
    }

    private func levelRow(_ owner: ShareOwnerCoordinator, i: Int, target: ShareTarget, title: String,
                          level: ShareLevel) -> some View {
        Menu {
            ForEach([ShareLevel?.none] + ShareLevel.allCases.reversed().map { Optional($0) }, id: \.self) { option in
                Button {
                    choose(owner, target: target, title: title, from: level, to: option)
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
            ValueRow(systemImage: target.kind == .tag ? "tag" : "waveform", tint: .neutral, title: title,
                     value: SharingCopy.level(level), accessory: .menu)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        .disabled(!syncOn)
        .accessibilityIdentifier(AX.Sharing.PersonDetail.item(i))
        .accessibilityValue(SharingCopy.level(level))
    }

    /// A higher level applies at once; a lower one, or Not shared, asks first (it deletes part or all of the person's
    /// copy, with any summary they made of it).
    private func choose(_ owner: ShareOwnerCoordinator, target: ShareTarget, title: String, from: ShareLevel,
                        to: ShareLevel?) {
        guard to != from else { return }
        if let to, to > from {
            apply(owner, target: target, level: to)
        } else {
            lowering = Lowering(target: target, title: title, from: from, to: to)
        }
    }

    private func apply(_ owner: ShareOwnerCoordinator, target: ShareTarget, level: ShareLevel?) {
        do { try owner.setShare(personID: personID, target: target, level: level) } catch { errorText = SharingCopy.inviteFailed }
    }

    private func lowerMessage(_ l: Lowering, name: String, index: SharingIndex?) -> String {
        guard l.to == nil else { return SharingCopy.shareLessMessage(name, from: l.from, to: l.to!) ?? "" }
        if case .tag(let id) = l.target {
            let count = index?.recordings.values.filter { $0.isReady && $0.tagIDs.contains(id) }.count ?? 0
            return SharingCopy.unshareTagMessage(count: count, tag: l.title, name)
        }
        return SharingCopy.unshareMessage(name)
    }

    /// The recordings a person's rules name: title and date.
    private func recordingRows(_ ids: [UUID]) -> [UUID: (title: String, date: Date)] {
        let wanted = Set(ids)
        guard !wanted.isEmpty else { return [:] }
        let all = (try? env.container.mainContext.fetch(FetchDescriptor<Recording>())) ?? []
        var out: [UUID: (title: String, date: Date)] = [:]
        for r in all where wanted.contains(r.id) { out[r.id] = (r.displayTitle, r.createdAt) }
        return out
    }

    // MARK: Name and stopping

    private func saveSenderName(_ owner: ShareOwnerCoordinator) {
        do {
            try owner.setSenderName(personID: personID, senderName)
            errorText = nil
        } catch {
            errorText = SharingCopy.nameTooLong(LibraryStore.maxShareNameLength)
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
