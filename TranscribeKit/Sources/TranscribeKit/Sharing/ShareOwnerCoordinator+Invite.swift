import Foundation

/// One invite of a contact (release 2, `contact-sharing-invite.md`): who, at which address, what they get.
public struct ContactInvite: Sendable, Equatable {
    /// A person already set up to invite again (the person page's Send Invite Again…), else nil: a person is made.
    public var personID: UUID?
    /// The new person's name only the owner sees: the voice's name, else the contact's given name.
    public var label: String
    /// The owner's name as the person sees it.
    public var senderName: String
    /// The voice the invite started from (a speaker's Invite…): the person is linked to it.
    public var voiceProfileID: UUID?
    /// The contact (`CNContact.identifier`), given to the voice on this device when it has none. Never synced.
    public var contactIdentifier: String?
    /// What is being shared, or nil to invite with nothing new shared (Send Invite Again…).
    public var target: ShareTarget?
    public var level: ShareLevel
    /// The address the user chose: Apple is asked for an Apple Account by it.
    public var address: InviteAddress

    public init(personID: UUID? = nil, label: String, senderName: String, voiceProfileID: UUID? = nil,
                contactIdentifier: String? = nil, target: ShareTarget?, level: ShareLevel, address: InviteAddress) {
        self.personID = personID; self.label = label; self.senderName = senderName
        self.voiceProfileID = voiceProfileID; self.contactIdentifier = contactIdentifier
        self.target = target; self.level = level; self.address = address
    }
}

/// What `ShareOwnerCoordinator.inviteContact` did.
public enum ContactInviteOutcome: Sendable, Equatable {
    /// The person is on their zone's share (pending): send them `link` (`InviteLink`), which opens only for them.
    case invited(personID: UUID, link: URL)
    /// Apple found no Apple Account for the address. Nothing was created, shared or sent (decision 5).
    case noAppleAccount
    /// The person's share already has someone who accepted: nothing changed; shares reach them as they are.
    case alreadyPaired(personID: UUID)
}

public extension ShareOwnerCoordinator {
    /// Invites a contact by address (decision 5: "The link works only for the people you invited"). In order:
    ///
    /// 1. Apple is asked whether the address has an Apple Account; with none, nothing is created and
    ///    `.noAppleAccount` comes back (the sheet offers the contact's other addresses; never a public link).
    /// 2. The person is made (or the given one used, its sender name updated), linked to the voice, the voice given
    ///    the contact when it has none, and the rule written at the level when there is a target.
    /// 3. The person's zone and zone-wide share are made (create-only, `publicPermission` none) and the person added
    ///    as a read-only participant by the address (`ShareTransport.inviteParticipant`: an earlier pending
    ///    participant of that zone is replaced in the same save; an accepted one is never replaced).
    /// 4. The participants are read at the next pass, which runs at once (copies go once someone is on the share).
    ///
    /// Throws `ShareTransportError.noAccount` when sync is off, paused or on another account, and the transport's
    /// errors (`.networkUnavailable` offline). Logs the zone name only, never the address, link or names.
    func inviteContact(_ invite: ContactInvite) async throws -> ContactInviteOutcome {
        guard let sync, sync.audioMayRun, scope != nil, await sync.currentAccountMatches() else {
            throw ShareTransportError.noAccount
        }
        guard invite.address.isUsable, try await transport.lookUpAppleAccount(invite.address) else {
            log.notice("share invite: no Apple Account for the address")
            return .noAppleAccount
        }
        guard let scope else { throw ShareTransportError.noAccount }

        let personID: UUID
        if let existing = invite.personID, (try? store.person(existing)) != nil {
            personID = existing
            if let name = try? LibraryStore.validShareName(invite.senderName),
               store.peopleSenderName(existing) != name {
                try setSenderName(personID: existing, name)
            }
        } else {
            personID = try createPerson(label: invite.label, senderName: invite.senderName)
        }
        try store.linkInvitedPerson(personID, voiceProfileID: invite.voiceProfileID,
                                    contactIdentifier: invite.contactIdentifier)
        if let target = invite.target {
            try setShare(personID: personID, target: target, level: invite.level)
        } else {
            revision += 1
        }

        let zone = ShareZoneName.zoneName(personID: personID)
        try await transport.ensureZone(zone)
        let made = try await transport.ensureZoneShare(zone)
        try recordParticipants(scope, zone: zone, status: made)
        lastInviteAt[personID] = clock.now
        let result = try await transport.inviteParticipant(zone, address: invite.address)
        switch result {
        case .noAppleAccount:
            // Apple's directory changed between the two questions: the person stays, not invited.
            log.notice("share \(zone, privacy: .public): invite found no Apple Account")
            return .noAppleAccount
        case .alreadyAccepted(let status):
            try recordParticipants(scope, zone: zone, status: status)
            log.notice("share \(zone, privacy: .public): invite left an accepted participant as it is")
            return .alreadyPaired(personID: personID)
        case .added(let status):
            try recordParticipants(scope, zone: zone, status: status)
            participantsDue.insert(personID)
            lastInviteAt[personID] = clock.now
            try? sharingStore.updateOwnedZone(scope, zoneName: zone) { $0.participantsCheckedAt = nil }
            log.notice("share \(zone, privacy: .public): participant invited by address")
            pump()
            guard let url = status.url, let link = InviteLink.make(shareURL: url) else {
                throw ShareTransportError.retryable(retryAfter: nil)
            }
            return .invited(personID: personID, link: link)
        }
    }
}

extension LibraryStore {
    /// The person's sender name, or nil when they are gone.
    func peopleSenderName(_ id: UUID) -> String? { (try? person(id))?.senderName }
}
