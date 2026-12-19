import Foundation

/// One address the invite can go to, with its Contacts label ("mobile", "work"), as the contact gave it.
public struct InviteAddressOption: Sendable, Hashable, Identifiable {
    public var address: InviteAddress
    /// The label as Contacts shows it (localised by the caller), or nil.
    public var label: String?

    public init(address: InviteAddress, label: String? = nil) {
        self.address = address
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = trimmed?.isEmpty == false ? trimmed : nil
    }

    /// Two spellings of one address are one option ("p:+61412555018", "e:karan@northside.build").
    public var id: String { (address.isPhone ? "p:" : "e:") + address.lookupValue }

    /// A mobile number (Messages reaches it): its label says mobile, iPhone or cell.
    public var isMobile: Bool {
        guard address.isPhone, let l = label?.lowercased() else { return false }
        return l.contains("mobile") || l.contains("iphone") || l.contains("cell")
    }
}

/// How the invite is sent: Messages for a phone number, Mail for an email address.
public enum InviteChannel: String, Sendable, Equatable {
    case messages, mail
}

/// The voice an invite starts from (a speaker's Invite…): shown as "Same person as the speaker Karan".
public struct InviteVoice: Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var slot: Int
    /// How many recordings the voice speaks in, or nil when not known.
    public var recordings: Int?

    public init(id: UUID, name: String, slot: Int, recordings: Int? = nil) {
        self.id = id; self.name = name; self.slot = slot; self.recordings = recordings
    }
}

/// What the invite screen does next after an outcome (`InviteContactModel.handle`, `composerFinished`).
public enum InviteContactStep: Sendable, Equatable {
    /// Open Messages or Mail with this link in the message.
    case compose(link: URL)
    /// Stay on the screen (an address Apple can't find, a cancelled composer, an error line).
    case stay
    /// Close the invite (and the share sheet) with this toast.
    case done(toast: String)
}

/// The Invite screen (board SH-iPhone-Invite; `contact-sharing-invite.md`): pure state and every rule the view needs.
/// The view keeps one as `@State`, calls `select`, `setLevel`, `senderName`, then `request()` for
/// `ShareOwnerCoordinator.inviteContact`, then `handle(_:)` with its outcome, then `composerFinished(sent:)`.
public struct InviteContactModel: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case editing
        /// Asking Apple and adding the person: the button shows progress and nothing can change.
        case sending
    }

    /// The contact as Contacts shows it ("Karan Mehta"); empty for a contact with no name of its own, which the screen
    /// then calls by the chosen address.
    public var contactName: String
    /// "Site lead · Northside Build", either part alone, or nil.
    public var contactSubtitle: String?
    public var contactIdentifier: String?
    public var voice: InviteVoice?
    /// Phone numbers first, then email addresses, each once.
    public private(set) var options: [InviteAddressOption]
    public private(set) var selectedID: InviteAddressOption.ID?
    /// Addresses Apple found no Apple Account for, this time on this screen.
    public private(set) var notFound: Set<InviteAddressOption.ID> = []
    public var level: ShareLevel
    public var senderName: String
    /// The name typed for a contact that has none (`asksForTheirName`); optional, the chosen address stands in for it.
    public var typedName = ""
    /// What is shared ("Site handover with Karan"), nil with no target.
    public var target: ShareTarget?
    public var targetTitle: String?
    /// The person once one is made (or the person page's), so trying again reuses them.
    public private(set) var personID: UUID?
    public private(set) var phase: Phase = .editing
    /// The line under the button after a failure (offline, sync off, other), or nil.
    public private(set) var errorLine: String?
    /// Sync on with an owner coordinator: else nothing can be sent (the share sheet's sync-needed state).
    public var canEdit: Bool

    public init(contactName: String, contactSubtitle: String? = nil, contactIdentifier: String? = nil,
                givenName: String? = nil, voice: InviteVoice? = nil, options: [InviteAddressOption],
                level: ShareLevel = SharingCopy.defaultLevel, senderName: String, target: ShareTarget?,
                targetTitle: String?, personID: UUID? = nil, canEdit: Bool = true) {
        self.contactName = contactName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sub = contactSubtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.contactSubtitle = sub?.isEmpty == false ? sub : nil
        self.contactIdentifier = contactIdentifier
        self.givenName = givenName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.voice = voice
        self.options = Self.ordered(options)
        self.level = level
        self.senderName = senderName
        self.target = target
        self.targetTitle = targetTitle
        self.personID = personID
        self.canEdit = canEdit
        self.selectedID = Self.firstChoice(self.options)?.id
    }

    /// Builds the model from what the Contacts picker gave (`InviteRecipient`) and any further labelled addresses of
    /// the same contact (`more`): the recipient's own phone and email come first in their kind, and a label from
    /// `more` names the same address there.
    public static func make(recipient: InviteRecipient, more: [InviteAddressOption] = [], subtitle: String? = nil,
                            givenName: String? = nil, voice: InviteVoice? = nil, level: ShareLevel?,
                            senderName: String?, target: ShareTarget?, targetTitle: String?, personID: UUID? = nil,
                            canEdit: Bool = true) -> InviteContactModel {
        var all: [InviteAddressOption] = []
        if let phone = recipient.phone { all.append(InviteAddressOption(address: .phone(phone))) }
        if let email = recipient.email { all.append(InviteAddressOption(address: .email(email))) }
        all += more
        return InviteContactModel(contactName: recipient.name, contactSubtitle: subtitle,
                                  contactIdentifier: recipient.contactIdentifier, givenName: givenName, voice: voice,
                                  options: all, level: level ?? SharingCopy.defaultLevel, senderName: senderName ?? "",
                                  target: target, targetTitle: targetTitle, personID: personID, canEdit: canEdit)
    }

    private var givenName: String?

    // MARK: Reading

    /// The name the screen uses: the voice's name, else the contact's given name,
    /// else the first word of the contact's name, at most 40 characters.
    public var personLabel: String {
        let candidates = [voice?.name, givenName, contactName.split(separator: " ").first.map(String.init), contactName,
                          typedName, selected?.address.display]
        for c in candidates {
            if let c, let valid = try? LibraryStore.validShareName(c) { return valid }
        }
        return String(contactName.prefix(LibraryStore.maxShareNameLength))
    }

    /// The name the person is saved with: the voice's, else the contact's whole name ("Karan Mehta"), so two Karans stay
    /// apart in the list of people; nothing to type.
    public var savedName: String {
        if voice == nil, let full = try? LibraryStore.validShareName(contactName) { return full }
        return personLabel
    }

    /// "Their name" shows only for a contact with no name of its own.
    public var asksForTheirName: Bool { voice == nil && contactName.isEmpty }

    public var title: String { SharingCopy.inviteTitle(personLabel) }

    /// The disc's letter.
    public var initial: String { personLabel.first.map { String($0).uppercased() } ?? "?" }

    public var selected: InviteAddressOption? { options.first { $0.id == selectedID } }

    public var channel: InviteChannel? { selected.map { $0.address.isPhone ? .messages : .mail } }

    public func isNotFound(_ option: InviteAddressOption) -> Bool { notFound.contains(option.id) }

    /// The row's second line: "mobile · Messages", or "No Apple Account found for …" once Apple said so.
    public func line(for option: InviteAddressOption) -> String {
        isNotFound(option) ? SharingCopy.inviteNotFound(option.address.display)
            : SharingCopy.inviteAddressLine(label: option.label, phone: option.address.isPhone)
    }

    /// The line under "Send the invite to" once an address was not found, or nil.
    public var notFoundHint: String? {
        guard !notFound.isEmpty else { return nil }
        return allNotFound ? SharingCopy.inviteNoneFound(personLabel) : SharingCopy.inviteTryAnother(personLabel)
    }

    public var allNotFound: Bool { !options.isEmpty && options.allSatisfy { notFound.contains($0.id) } }

    /// The voice row's line, or nil without a voice.
    public var voiceLine: String? { voice.map { SharingCopy.inviteVoiceLine(name: $0.name, recordings: $0.recordings) } }

    public var senderNameIsValid: Bool { (try? LibraryStore.validShareName(senderName)) != nil }

    public var buttonTitle: String { SharingCopy.inviteSend(channel ?? .messages) }

    public var isSendEnabled: Bool {
        guard canEdit, phase == .editing, let selected, !isNotFound(selected), selected.address.isUsable else {
            return false
        }
        return senderNameIsValid
    }

    /// Nothing can change while sending.
    public var isLocked: Bool { phase != .editing || !canEdit }

    // MARK: Editing

    public mutating func select(_ id: InviteAddressOption.ID) {
        guard !isLocked, options.contains(where: { $0.id == id }) else { return }
        selectedID = id
        errorLine = nil
    }

    public mutating func setLevel(_ level: ShareLevel) {
        guard !isLocked else { return }
        self.level = level
    }

    public mutating func setSenderName(_ name: String) {
        guard !isLocked else { return }
        senderName = name
    }

    public mutating func setTypedName(_ name: String) {
        guard !isLocked, asksForTheirName else { return }
        typedName = name
    }

    // MARK: Sending

    /// The invite to run for Send or Copy Invite Link, or nil when it can't go; marks the screen as sending.
    public mutating func request() -> ContactInvite? {
        guard isSendEnabled, let selected, let sender = try? LibraryStore.validShareName(senderName) else { return nil }
        phase = .sending
        errorLine = nil
        return ContactInvite(personID: personID, label: savedName, senderName: sender, voiceProfileID: voice?.id,
                             contactIdentifier: contactIdentifier, target: target, level: level,
                             address: selected.address)
    }

    /// What to do with the coordinator's outcome.
    public mutating func handle(_ outcome: ContactInviteOutcome) -> InviteContactStep {
        phase = .editing
        switch outcome {
        case .invited(let id, let link):
            personID = id
            return .compose(link: link)
        case .noAppleAccount:
            if let selectedID { notFound.insert(selectedID) }
            return .stay
        case .alreadyPaired(let id):
            personID = id
            return .done(toast: SharingCopy.inviteAlreadyPaired(personLabel))
        }
    }

    /// The invite failed with `error`: the line to show (offline, sync off, anything else).
    public mutating func failed(_ error: any Error) {
        phase = .editing
        errorLine = SharingCopy.inviteError(error, name: personLabel)
    }

    /// The composer closed: sent → done with a toast; cancelled or failed → stay (the person stays invited; Send
    /// again opens the composer again with the same link).
    public func composerFinished(sent: Bool) -> InviteContactStep {
        sent ? .done(toast: SharingCopy.inviteSent(personLabel)) : .stay
    }

    /// The link was copied: done with a toast that says it opens only for them (decision 5).
    public var copiedToast: String { SharingCopy.inviteLinkCopied(personLabel) }

    /// The message the composer starts with.
    public func messageBody(link: URL) -> String {
        SharingCopy.inviteMessage(sender: senderNameForMessage, title: targetTitle, target: target, link: link)
    }

    /// The mail's subject.
    public var mailSubject: String { SharingCopy.inviteSubject(sender: senderNameForMessage, target: target) }

    private var senderNameForMessage: String { (try? LibraryStore.validShareName(senderName)) ?? senderName }

    // MARK: Rules

    /// Phones first, then emails, each address once (a label from a later duplicate fills a missing one); unusable
    /// addresses are dropped.
    static func ordered(_ options: [InviteAddressOption]) -> [InviteAddressOption] {
        var out: [InviteAddressOption] = []
        for option in options where option.address.isUsable {
            if let i = out.firstIndex(where: { $0.id == option.id }) {
                if out[i].label == nil { out[i].label = option.label }
            } else {
                out.append(option)
            }
        }
        return out.filter { $0.address.isPhone } + out.filter { !$0.address.isPhone }
    }

    /// The first mobile number, else the first email, else the first phone number.
    static func firstChoice(_ options: [InviteAddressOption]) -> InviteAddressOption? {
        options.first(where: \.isMobile) ?? options.first { !$0.address.isPhone } ?? options.first
    }
}
