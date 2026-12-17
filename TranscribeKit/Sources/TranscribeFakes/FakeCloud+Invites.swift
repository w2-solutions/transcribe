import Foundation
import TranscribeKit

/// Inviting a contact by address in the fake cloud (release 2, `contact-sharing.md` "Release 2: Invite a contact"), as
/// `CloudKitShareTransport+Invite.swift` does with CloudKit: Apple's directory is a map from an address
/// (`InviteAddress.lookupValue`) to an account, set by tests and scenarios with `registerAppleAccount`. An address not
/// in it has no Apple Account. Adding someone keeps one person per zone: pending participants of someone else are
/// removed, an accepted one is never replaced, and `publicPermission` is never changed.
public extension FakeCloud {
    /// `address` belongs to the Apple Account `account` (any spelling of the same address finds it).
    func registerAppleAccount(_ address: InviteAddress, account: String) {
        sharing.appleAccounts[address.lookupValue] = account
    }

    /// The account an address finds, or nil.
    func appleAccount(for address: InviteAddress) -> String? {
        sharing.appleAccounts[address.lookupValue]
    }
}

extension FakeCloud {
    func lookUpAppleAccount(_ address: InviteAddress) throws -> Bool {
        try shareGate(.lookUpAppleAccount)
        return address.isUsable && sharing.appleAccounts[address.lookupValue] != nil
    }

    func ownedInviteParticipant(owner: String, zoneName: String, address: InviteAddress) throws -> ShareInviteResult {
        try shareGate(.inviteParticipant)
        guard address.isUsable, let account = sharing.appleAccounts[address.lookupValue], account != owner else {
            return .noAppleAccount
        }
        guard let zone = sharing.zones[owner]?[zoneName] else { throw ShareTransportError.zoneMissing }
        guard let share = zone.share else { throw ShareTransportError.notFound }
        let live = share.participants.filter { $0.value.acceptance != .removed }
        if live[account] != nil { return .added(share.status) }
        if live.contains(where: { $0.value.acceptance == .accepted }) { return .alreadyAccepted(share.status) }
        for (other, p) in share.participants where other != account && p.acceptance == .pending {
            revoke(owner: owner, zoneName: zoneName, participant: other)
        }
        invite(owner: owner, zoneName: zoneName, participant: account)
        guard let saved = sharing.zones[owner]?[zoneName]?.share else { throw ShareTransportError.notFound }
        return .added(saved.status)
    }
}
