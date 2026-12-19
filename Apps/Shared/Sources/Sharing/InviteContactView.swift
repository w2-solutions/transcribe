import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Invite a contact (release 2, tranche 4.3; board SH-iPhone-Invite; `contact-sharing-invite.md`): pushed inside the
/// share sheet ("Back") from a speaker's Invite… or Add from Contacts…, or a sheet of its own ("Cancel") from the
/// person page's Invite.
///
/// Top to bottom: the contact card; "Voice" when the invite starts from a speaker; "Send the invite to" (a radio row
/// per phone number and email address; an address Apple can't find turns amber); "Karan gets" (the share sheet's level
/// control); "Karan sees you as Liam" with Change (a field only while Transcribe does not know the user's name); then "Send Invite in Messages" (or Mail) and "Copy Invite Link". Every rule
/// is in `InviteContactModel`; the work is `ShareOwnerCoordinator.inviteContact` (Apple is asked first, and with no
/// Apple Account nothing is created, shared or sent), then Messages or Mail with the invite link. Nothing is sent
/// unless the user sends it in the composer.
struct InviteContactView: View {
    enum Leading { case back, cancel }

    let request: InviteContactRequest
    var leading: Leading = .back
    let onBack: () -> Void
    /// The invite is done: close with this toast.
    let onDone: (String) -> Void

    @Environment(AppEnvironment.self) private var env
    @State private var model: InviteContactModel?
    /// The user's own name is being typed: Transcribe does not know it, or Change was chosen.
    @State private var editsSender = false

    private var owner: ShareOwnerCoordinator? { env.sync?.sharing }
    private var syncOn: Bool { env.sync != nil && env.settings.syncEnabled }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                if let model {
                    content(model)
                        .padding(.horizontal, ShareSheetMetrics.inset)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        }
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Invite.screen)
        .interactiveDismissDisabled(model?.phase == .sending)
        .fakeInviteComposer()
        .onAppear { if model == nil { build() } }
        .onChange(of: syncOn) { _, on in model?.canEdit = on && owner != nil }
    }

    // MARK: Header

    /// The Mac's sheets start their title at the cards' left edge (`MacSheetTitle`), after Back; Cancel is in the foot.
    @ViewBuilder private var header: some View {
        #if os(macOS)
        HStack(spacing: 2) {
            if leading == .back {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: SheetChromeMetrics.backButton, height: SheetChromeMetrics.backButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .padding(.leading, -10)
                .help(SharingCopy.inviteBack)
                .accessibilityLabel(SharingCopy.inviteBack)
                .disabled(model?.phase == .sending)
                .accessibilityIdentifier(AX.Invite.back)
            }
            Text(model?.title ?? "")
                .font(SheetChromeMetrics.titleFont)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AX.Invite.title)
            Spacer(minLength: 0)
        }
        .frame(minHeight: SheetChromeMetrics.backButton)
        .padding(.horizontal, ShareSheetMetrics.inset)
        .padding(.top, SheetChromeMetrics.inset - 4)
        .padding(.bottom, SheetChromeMetrics.titleBottom)
        #else
        centredHeader
        #endif
    }

    private var centredHeader: some View {
        ZStack {
            Text(model?.title ?? "")
                .font(.headline)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .padding(.horizontal, 96)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AX.Invite.title)
            HStack {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        if leading == .back { Image(systemName: "chevron.left").fontWeight(.semibold) }
                        Text(leading == .back ? SharingCopy.inviteBack : SharingCopy.cancel)
                    }
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .disabled(model?.phase == .sending)
                .accessibilityIdentifier(AX.Invite.back)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: Content

    @ViewBuilder private func content(_ model: InviteContactModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            contactCard(model)
            if let line = model.voiceLine, let voice = model.voice {
                ListCard {
                    HStack(spacing: ShareSheetMetrics.gap) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(SharingCopy.inviteVoice).font(.callout).foregroundStyle(DS.Colour.ink)
                            Text(line).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        SpeakerChip(name: voice.name, slot: voice.slot, style: .filled, size: .compact)
                    }
                    .frame(minHeight: ShareSheetMetrics.rowHeight)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(AX.Invite.voice)
                }
            }
            if !syncOn {
                Text(SharingCopy.syncNeeded)
                    .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .staticTextOnMac()
            }

            SectionHeading(SharingCopy.inviteSendTo, style: .list)
            if model.options.isEmpty {
                Text(SharingCopy.inviteNoAddresses(model.personLabel))
                    .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .staticTextOnMac()
            } else {
                ListCard {
                    ForEach(Array(model.options.enumerated()), id: \.element.id) { i, option in
                        addressRow(model, option, index: i)
                    }
                }
            }
            if let hint = model.notFoundHint {
                Text(hint)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier(AX.Invite.notFound)
                    .staticTextOnMac()
            }

            SectionHeading(SharingCopy.inviteTheyGet(model.personLabel), style: .list)
            LevelSegmentedControl(SharingCopy.sheetWhatTheyGet, options: ShareSheetModel.levelTitles,
                                  selection: levelBinding, explanations: ShareSheetModel.levelLines,
                                  id: AX.Invite.level,
                                  optionIDs: ShareSheetModel.levelOptions.map { AX.Invite.levelOption($0.rawValue) },
                                  accessibilityValues: ShareSheetModel.levelOptions.map(\.rawValue),
                                  explanationID: AX.Invite.levelLine)
                .disabled(model.isLocked)

            if model.asksForTheirName {
                SectionHeading(SharingCopy.theirName, style: .list)
                ListCard {
                    TextField(model.selected?.address.display ?? SharingCopy.theirName, text: typedNameBinding)
                        .textFieldStyle(.plain)
                        .frame(minHeight: ShareSheetMetrics.rowHeight)
                        .disabled(model.isLocked)
                        .accessibilityLabel(SharingCopy.theirName)
                        .accessibilityIdentifier(AX.Sharing.AddPerson.name)
                }
            }
            senderName(model)
        }
    }

    /// The user's own name on the invite. Known (their voice, or the last invite): a quiet line with Change, nothing
    /// to type. Not known: asked once, worded so it cannot be read as the contact's name (Liam, 2026-12-19).
    @ViewBuilder private func senderName(_ model: InviteContactModel) -> some View {
        if editsSender {
            SectionHeading(SharingCopy.inviteYourName, style: .list)
            ListCard {
                TextField(SharingCopy.inviteYourName, text: senderBinding)
                    .textFieldStyle(.plain)
                    .frame(minHeight: ShareSheetMetrics.rowHeight)
                    .disabled(model.isLocked)
                    .accessibilityIdentifier(AX.Invite.senderName)
            }
            Text(SharingCopy.inviteYourNameHelp(model.personLabel))
                .font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .staticTextOnMac()
        } else {
            ListCard {
                HStack(spacing: ShareSheetMetrics.gap) {
                    // One phrase on one baseline, a word space apart ("Karan sees you as Liam"), not two columns; a
                    // long name is the part that is cut.
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(SharingCopy.inviteSeesYouAs(model.personLabel))
                            .font(.callout).foregroundStyle(DS.Colour.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Text(model.senderName)
                            .font(.callout.weight(.medium)).foregroundStyle(DS.Colour.ink).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    // The whole row's height and a full-width target are the button's, not only its word.
                    Button { editsSender = true } label: {
                        Text(SharingCopy.inviteChangeName)
                            .font(.callout)
                            .foregroundStyle(DS.Colour.accentText)
                            .frame(minWidth: DS.Space.hit, minHeight: ShareSheetMetrics.rowHeight, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isLocked)
                    .accessibilityIdentifier(AX.Invite.changeSenderName)
                }
                .frame(minHeight: ShareSheetMetrics.rowHeight)
            }
        }
    }

    private func contactCard(_ model: InviteContactModel) -> some View {
        ListCard {
            HStack(spacing: ShareSheetMetrics.gap) {
                PersonDisc(initial: model.initial, slot: model.voice?.slot, diameter: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.contactName.isEmpty ? model.personLabel : model.contactName).font(.headline).foregroundStyle(DS.Colour.ink).lineLimit(2)
                    if let sub = model.contactSubtitle {
                        Text(sub).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Invite.contact)
        }
    }

    /// One address: the address, its line ("mobile · Messages", or amber "No Apple Account found for …"), and a radio
    /// mark. The whole row chooses it.
    private func addressRow(_ model: InviteContactModel, _ option: InviteAddressOption, index: Int) -> some View {
        let isSelected = model.selectedID == option.id
        let isNotFound = model.isNotFound(option)
        var states: [String] = []
        if isSelected { states.append("selected") }
        if isNotFound { states.append("notFound") }
        return Button { self.model?.select(option.id) } label: {
            HStack(spacing: ShareSheetMetrics.gap) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.address.display).font(.callout).foregroundStyle(DS.Colour.ink).lineLimit(1)
                    Text(model.line(for: option))
                        .font(DS.Typo.meta)
                        .foregroundStyle(isNotFound ? DS.Colour.warningText : DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? DS.Colour.accent : DS.Colour.ink.opacity(0.28))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: ShareSheetMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isLocked)
        .accessibilityValue(states.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(AX.Invite.address(index))
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        VStack(spacing: 8) {
            if let error = model?.errorLine {
                Text(error)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier(AX.Invite.error)
                    .staticTextOnMac()
            }
            if model?.phase == .sending {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(SharingCopy.inviteSending).font(DS.Typo.meta).foregroundStyle(DS.Colour.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AX.Invite.progress)
            }
            #if os(macOS)
            macButtons
            #else
            phoneButtons
            #endif
        }
        .padding(.horizontal, ShareSheetMetrics.inset)
        .padding(.top, 8)
        .padding(.bottom, Self.footInset)
        .background(DS.Colour.ground)
    }

    #if os(macOS)
    private static let footInset: CGFloat = SheetChromeMetrics.inset

    /// The Mac sheets' button row: pills at the bottom right, Send the one accent action.
    private var macButtons: some View {
        let title = model?.buttonTitle ?? SharingCopy.inviteSend(.messages)
        let enabled = model?.isSendEnabled ?? false
        return HStack(spacing: SheetChromeMetrics.buttonGap) {
            if leading == .cancel {
                Button(SharingCopy.cancel, action: onBack)
                    .buttonStyle(PillButtonStyle(.neutral))
                    .keyboardShortcut(.cancelAction)
                    .disabled(model?.phase == .sending)
                    .accessibilityIdentifier(AX.Invite.back)
            }
            Spacer(minLength: 0)
            Button(SharingCopy.inviteCopyLink) { send(copyOnly: true) }
                .buttonStyle(PillButtonStyle(.neutral))
                .disabled(!enabled)
                .accessibilityIdentifier(AX.Invite.copyLink)
            Button(title) { send(copyOnly: false) }
                .buttonStyle(PillButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!enabled)
                .accessibilityLabel(title)
                .accessibilityValue(title)
                .accessibilityIdentifier(AX.Invite.send)
        }
        .padding(.top, 4)
    }
    #else
    private static let footInset: CGFloat = 12

    @ViewBuilder private var phoneButtons: some View {
            let title = model?.buttonTitle ?? SharingCopy.inviteSend(.messages)
            let enabled = model?.isSendEnabled ?? false
            Button { send(copyOnly: false) } label: {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(enabled ? DS.Colour.onAccent : DS.Colour.ink.opacity(0.38))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: ShareSheetMetrics.buttonHeight)
                    .background(Capsule().fill(enabled ? DS.Colour.accent : DS.Colour.ink.opacity(0.08)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel(title)
            .accessibilityValue(title)
            .accessibilityIdentifier(AX.Invite.send)
            Button(SharingCopy.inviteCopyLink) { send(copyOnly: true) }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(enabled ? DS.Colour.accentText : DS.Colour.tertiary)
                .frame(minHeight: DS.Space.hit)
                .disabled(!enabled)
                .accessibilityIdentifier(AX.Invite.copyLink)
    }
    #endif

    private var levelBinding: Binding<Int> {
        Binding(get: { model.map { ShareSheetModel.levelOptions.firstIndex(of: $0.level) ?? 1 } ?? 1 },
                set: { i in
                    guard ShareSheetModel.levelOptions.indices.contains(i) else { return }
                    model?.setLevel(ShareSheetModel.levelOptions[i])
                })
    }

    private var senderBinding: Binding<String> {
        Binding(get: { model?.senderName ?? "" }, set: { model?.setSenderName($0) })
    }

    private var typedNameBinding: Binding<String> {
        Binding(get: { model?.typedName ?? "" }, set: { model?.setTypedName($0) })
    }

    // MARK: Building and sending

    private func build() {
        let r = request
        let sender = r.personID.flatMap { owner?.person($0)?.senderName }
            ?? owner?.defaultSenderName()
            ?? owner?.people().last?.senderName
            ?? Self.accountName
        model = InviteContactModel.make(recipient: r.recipient, more: r.more, subtitle: r.subtitle,
                                        givenName: r.givenName, voice: r.voice, level: r.level, senderName: sender,
                                        target: r.target, targetTitle: r.targetTitle, personID: r.personID,
                                        canEdit: syncOn && owner != nil)
        editsSender = model?.senderNameIsValid != true
    }

    /// The Mac account's name ("Liam Wynne"), so nothing is asked there; iOS tells no app its owner's name.
    private static var accountName: String? {
        #if os(macOS)
        let name = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
        #else
        nil
        #endif
    }

    /// Send (or Copy Invite Link): invite through the coordinator, then Messages or Mail with the link (or the
    /// clipboard), and close once the message was sent.
    private func send(copyOnly: Bool) {
        guard let owner, var m = model, let invite = m.request() else { return }
        model = m
        Task { @MainActor in
            do {
                let outcome = try await owner.inviteContact(invite)
                guard var current = model else { return }
                let step = current.handle(outcome)
                model = current
                await follow(step, copyOnly: copyOnly)
            } catch {
                model?.failed(error)
            }
        }
    }

    private func follow(_ step: InviteContactStep, copyOnly: Bool) async {
        switch step {
        case .stay:
            return
        case .done(let toast):
            onDone(toast)
        case .compose(let link):
            guard let m = model, let selected = m.selected else { return }
            if copyOnly {
                InviteClipboard.copy(link.absoluteString)
                onDone(m.copiedToast)
                return
            }
            let body = m.messageBody(link: link)
            let result = await InviteComposer.present(channel: m.channel ?? .messages, to: selected.address.display,
                                                      subject: m.mailSubject, body: body)
            switch result {
            case .sent:
                if case .done(let toast) = m.composerFinished(sent: true) { onDone(toast) }
            case .cancelled:
                return
            case .unavailable:
                // No Messages or Mail here: the message goes to the clipboard, ready to paste anywhere.
                InviteClipboard.copy(body)
                onDone(SharingCopy.inviteMessageCopied(m.personLabel))
            }
        }
    }
}

// MARK: - Presenting it

/// What Invite is opened with: the contact (as the Contacts picker gave it, with any further labelled addresses), the
/// voice it starts from, and what is shared.
struct InviteContactRequest: Identifiable, Equatable {
    let id = UUID()
    var recipient: InviteRecipient
    var more: [InviteAddressOption] = []
    var subtitle: String?
    var givenName: String?
    var voice: InviteVoice?
    var target: ShareTarget?
    var targetTitle: String?
    /// The level the screen starts at (the share sheet's), else Transcript.
    var level: ShareLevel?
    /// A person already set up (the person page's Send Invite Again…).
    var personID: UUID?
}

extension InviteContactRequest {
    /// Invite for a contact (picked, or just made with New Contact…): the card's full name, every labelled number and
    /// address beyond the recipient's own, the job line, and the voice the contact is linked to here, if any (whose
    /// name the person then takes). Used by the share sheet's Add from Contacts… and Settings → Sharing (no target).
    @MainActor
    static func forContact(_ card: ContactCard, book: ContactBook?, profiles: [VoiceProfile],
                           target: ShareTarget? = nil, targetTitle: String? = nil,
                           level: ShareLevel? = nil) -> InviteContactRequest {
        let voiceID = book?.profileID(forContact: card.identifier)
        let profile = voiceID.flatMap { id in profiles.first { $0.id == id } }
        var recipient = InviteRecipient.make(card: card, voiceName: profile?.name)
        // Invite's card shows the contact as Contacts names it ("Karan Mehta"); the person's label comes from the
        // voice, else the given name (`InviteContactModel.personLabel`). A contact with no name of its own goes in
        // without one, and the chosen address stands in for it.
        recipient.name = card.ownName ?? ""
        let more = card.phones.map { InviteAddressOption(address: .phone($0.value), label: $0.label) }
            + card.emails.map { InviteAddressOption(address: .email($0.value), label: $0.label) }
        let voice = profile.map { p in
            InviteVoice(id: p.id, name: p.name, slot: p.colourSlot,
                        recordings: Set(p.speakers.compactMap { $0.recording?.id }).count)
        }
        return InviteContactRequest(recipient: recipient, more: more, subtitle: card.detailLine,
                                    givenName: card.ownName == nil ? nil : card.shortName, voice: voice,
                                    target: target, targetTitle: targetTitle, level: level)
    }
}

/// Invite pushed over the share sheet's content (the sheet keeps its detents; "Back" returns to it).
private struct InviteContactPresentation: ViewModifier {
    @Binding var request: InviteContactRequest?
    let onDone: (String) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(request != nil)
            .overlay {
                if let r = request {
                    InviteContactView(request: r, leading: .back, onBack: { request = nil },
                                      onDone: { toast in
                                          request = nil
                                          onDone(toast)
                                      })
                    .id(r.id)
                    .transition(.move(edge: .trailing))
                }
            }
            .animation(.default, value: request?.id)
    }
}

/// Invite as a sheet of its own ("Cancel"), for the person page.
private struct InviteContactSheet: ViewModifier {
    @Binding var request: InviteContactRequest?
    let onDone: (String) -> Void

    func body(content: Content) -> some View {
        content.sheet(item: $request) { r in
            InviteContactView(request: r, leading: .cancel, onBack: { request = nil },
                              onDone: { toast in
                                  request = nil
                                  onDone(toast)
                              })
            .sheetSizing(minWidth: 440, minHeight: 500)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }
}

extension View {
    /// Pushes Invite over this view (the share sheet) while `request` is set; `onDone` gets the toast.
    func inviteContact(_ request: Binding<InviteContactRequest?>, onDone: @escaping (String) -> Void) -> some View {
        modifier(InviteContactPresentation(request: request, onDone: onDone))
    }

    /// Shows Invite as a sheet while `request` is set (the person page's Invite); `onDone` gets the toast.
    func inviteContactSheet(_ request: Binding<InviteContactRequest?>, onDone: @escaping (String) -> Void) -> some View {
        modifier(InviteContactSheet(request: request, onDone: onDone))
    }
}

// MARK: - Release switches and test hooks

/// Contacts on a person (`ContactsRelease.contactsOnPerson`): on in every build, Release included, on the iPhone (from
/// 2026-12-17) and the Mac (from V12, `contact-sync.md`). `Composition.contactsAccess` reads it: with it off,
/// `AppEnvironment.contacts` is nil and every contact control is hidden.
enum ContactsOnPersonRelease {
    static var isOn: Bool { ContactsRelease.contactsOnPerson(platform: DevicePlatform.current) }
}

/// Release 2's contact invites (`ContactsRelease.invites`; the iPhone from 2026-12-17, the Mac from 2026-12-18):
/// Invite…, the share sheet's "In this recording" and "Add from Contacts…", and the person page's invite through
/// Messages or Mail. Every invite place checks this switch itself, so having Contacts never turns an invite on. Debug builds have it, except UI-test runs without
/// `TRANSCRIBE_CONTACT_INVITES=1`, which see what a Release build shows.
enum ContactInvitesRelease {
    static var isOn: Bool {
        #if DEBUG
        let debugBuild = true
        #else
        let debugBuild = false
        #endif
        return ContactsRelease.invites(platform: DevicePlatform.current, debugBuild: debugBuild,
                                       arguments: ProcessInfo.processInfo.arguments,
                                       environment: ProcessInfo.processInfo.environment)
    }
}
