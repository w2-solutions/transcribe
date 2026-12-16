import CloudKit
import Foundation
import os
import TranscribeKit
import TranscribeObjCGuard

/// Inviting a contact by address (release 2, `contact-sharing.md` "Release 2: Invite a contact"): Apple is asked for the
/// Apple Account behind a phone number or email (`CKFetchShareParticipantsOperation` with `LookupInfo(phoneNumber:)` or
/// `LookupInfo(emailAddress:)`), and that participant is added, read-only, to the person's zone-wide share. The share's
/// `publicPermission` stays none: the link opens nothing for anyone the share does not list (decision 5).
///
/// - A participant Apple returns with `hasiCloudAccount` false, or an `unknownItem`, is "no Apple Account": nothing is
///   saved, and no public link is ever made instead.
/// - One person per zone (`sharing.md`): pending participants of someone else are removed in the same save; an accepted
///   one is never replaced. `addParticipant` and `removeParticipant` run inside `TRCatchException`.
/// - Logs: the zone name, counts and CKError codes. Never the address, the participant or the link.
extension CloudKitShareTransport {
    static let inviteGroup = "share-invite"

    public func lookUpAppleAccount(_ address: InviteAddress) async throws -> Bool {
        let container = try openContainer()
        return try await run("share invite lookup", group: Self.inviteGroup) {
            try await Self.lookUpParticipant(address, in: container) != nil
        }
    }

    public func inviteParticipant(_ zoneName: String, address: InviteAddress) async throws -> ShareInviteResult {
        let container = try openContainer()
        let database = container.privateCloudDatabase
        let zoneID = CKShareCodec.ownedZoneID(zoneName)
        return try await run("share invite \(zoneName)", group: Self.inviteGroup) {
            guard let found = try await Self.lookUpParticipant(address, in: container) else {
                Self.log.notice("share invite \(zoneName, privacy: .public): no Apple Account for the address")
                return .noAppleAccount
            }
            let newIdentity = CKShareCodec.identity(found)
            var conflicts = 0
            while true {
                guard let share = try await Self.fetchShare(zoneID, in: database) else { throw ShareTransportError.notFound }
                let others = share.participants.filter { $0.role != .owner && $0.acceptanceStatus != .removed }
                if let newIdentity, others.contains(where: { CKShareCodec.identity($0) == newIdentity }) {
                    Self.log.notice("share invite \(zoneName, privacy: .public): already on the share")
                    return .added(CKShareCodec.status(share))
                }
                if others.contains(where: { $0.acceptanceStatus == .accepted }) {
                    Self.log.notice("share invite \(zoneName, privacy: .public): someone else has accepted; nothing changed")
                    return .alreadyAccepted(CKShareCodec.status(share))
                }
                // Pending invitees of someone else go, and a removed entry of this person, so the share lists one.
                let toRemove = share.participants.filter { p in
                    guard p.role != .owner else { return false }
                    if p.acceptanceStatus == .pending { return true }
                    return p.acceptanceStatus == .removed && newIdentity != nil && CKShareCodec.identity(p) == newIdentity
                }
                for p in toRemove {
                    if let raised = TRCatchException({ share.removeParticipant(p) }) {
                        Self.log.error("share invite \(zoneName, privacy: .public): removing raised \(raised.name.rawValue, privacy: .public)")
                        throw ShareTransportError.other(code: -2)
                    }
                }
                if let raised = TRCatchException({
                    found.permission = .readOnly
                    share.addParticipant(found)
                }) {
                    Self.log.error("share invite \(zoneName, privacy: .public): adding raised \(raised.name.rawValue, privacy: .public)")
                    throw ShareTransportError.other(code: -2)
                }
                let result = try await database.configuredWith(configuration: Self.configuration(nil),
                                                               group: Self.group(Self.inviteGroup)) { db in
                    try await db.modifyRecords(saving: [share], deleting: [], savePolicy: .ifServerRecordUnchanged,
                                               atomically: false)
                }
                switch result.saveResults[share.recordID] {
                case .success(let saved as CKShare)?:
                    Self.log.notice("share invite \(zoneName, privacy: .public): 1 added, \(toRemove.count, privacy: .public) removed")
                    return .added(CKShareCodec.status(saved))
                case .failure(let error)? where (error as? CKError)?.code == .serverRecordChanged:
                    conflicts += 1
                    guard conflicts < 2 else { throw ShareTransportError.retryable(retryAfter: nil) }
                    Self.log.notice("share invite \(zoneName, privacy: .public): changed on the server, trying again")
                    continue
                case .failure(let error)?: throw error
                default: throw ShareTransportError.retryable(retryAfter: nil)
                }
            }
        }
    }

    /// The participant Apple finds for `address`; nil when Apple finds no Apple Account (`unknownItem`, or a
    /// participant with no iCloud account). Other failures throw.
    static func lookUpParticipant(_ address: InviteAddress, in container: CKContainer) async throws -> CKShare.Participant? {
        guard address.isUsable else { return nil }
        let info: CKUserIdentity.LookupInfo
        switch address {
        case .email: info = CKUserIdentity.LookupInfo(emailAddress: address.lookupValue)
        case .phone: info = CKUserIdentity.LookupInfo(phoneNumber: address.lookupValue)
        }
        let operation = CKFetchShareParticipantsOperation(userIdentityLookupInfos: [info])
        operation.configuration = configuration(nil)
        operation.group = group(inviteGroup)
        let found = OSAllocatedUnfairLock<Result<CKShare.Participant, any Error>?>(initialState: nil)
        operation.perShareParticipantResultBlock = { @Sendable _, result in found.withLock { $0 = result } }
        let error = await runInContainer(operation, in: container) { done in
            operation.fetchShareParticipantsResultBlock = done
        }
        switch found.withLock({ $0 }) {
        case .success(let p)?:
            return p.userIdentity.hasiCloudAccount ? p : nil
        case .failure(let e)?:
            if CKShareCodec.transportError(e) == .notFound { return nil }
            throw e
        case nil:
            if let error {
                if CKShareCodec.transportError(error) == .notFound { return nil }
                throw error
            }
            return nil
        }
    }
}
