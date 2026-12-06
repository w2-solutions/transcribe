import Foundation
import TranscribeKit

/// The fake cloud's record-level audio shares (`one-copy` design, section 5): per owner account, one share per
/// recording (`as.<id>` on `af.<id>` in the owner's `Audio` zone) with a link (`https://www.icloud.com/share/0fakeaudio-<n>`)
/// and participants by account. As `CKShare.URL` is ("stable and persists across shares and reshares of the same root
/// record"), a recording's link never changes: a share deleted and made again on the same root has the same one. A participant's identity is their account string, as zone shares report it too.
///
/// - The owner's adds look each account up and fail `.notFound` for an account the fake does not know (no database,
///   no feed, no zone share listing it, no audio).
/// - A change sequence per owner gives `fetchAudioShares` its tokens; deleting the `Audio` zone starts a new
///   incarnation, so older tokens expire.
/// - Deleting a root (`AudioTransfer.delete`) or the `Audio` zone deletes its share.
/// - A recipient's metadata for a link: pending or accepted for a participant, `.unavailable` otherwise, `.ownShare`
///   for the owner. Reading `af.` from an owner's `Audio` zone needs this account accepted on one of that owner's
///   shares (else `.zoneMissing`, as the real result was), and on that recording's (else `.notFound`).
///
/// `FakeShareTransport` is the only client besides the test controls here. Every request first fails
/// `.networkUnavailable` while the network is down, then takes a failure injected with `failNextShare` for its op.
extension FakeCloud {
    /// One record-level share.
    public struct FakeRecordShare: Sendable, Equatable {
        public var url: URL
        public var participants: [String: FakeShareParticipant]
        /// Its participants' identities cannot be read (`setAudioShareIdentityUnreadable`): they report none, and a
        /// removal by identity finds nobody.
        public var identityUnreadable: Bool
    }

    /// The prefix of every fake audio share link.
    public static let audioShareLinkPrefix = "https://www.icloud.com/share/0fakeaudio-"

    // MARK: Test controls

    /// The participants of `owner`'s share of `recordingID` report no identity from now on (design, section 2 L).
    public func setAudioShareIdentityUnreadable(owner: String, recordingID: UUID) {
        audioShareState.shares[owner]?[recordingID]?.identityUnreadable = true
        bumpAudioShare(owner: owner, recordingID: recordingID)
    }

    /// The most participants besides the owner one share may have (CloudKit's is 100); an add past it fails
    /// `.tooManyParticipants`.
    public func setAudioShareParticipantLimit(_ n: Int) { audioShareState.participantLimit = max(0, n) }

    // MARK: Inspection

    /// `owner`'s share of `recordingID`; nil when there is none.
    public func audioShare(owner: String, recordingID: UUID) -> FakeRecordShare? {
        audioShareState.shares[owner]?[recordingID]
    }

    /// Every share of `owner`, by recording.
    public func audioShares(owner: String) -> [UUID: FakeRecordShare] { audioShareState.shares[owner] ?? [:] }

    /// The owners' `Audio` zones `account`'s shared database holds: one per owner with a share that lists the account as
    /// accepted, however many recordings that owner shares with it.
    public func sharedAudioZones(account: String) -> [SharedZoneID] {
        audioShareState.shares.compactMap { owner, shares in
            shares.values.contains { $0.participants[account]?.acceptance == .accepted }
                ? SharedZoneID(zoneName: AudioZoneName.zoneName, ownerName: owner) : nil
        }.sorted { $0.ownerName < $1.ownerName }
    }

    /// How many audio shares accounts accepted (a link already accepted is not counted again).
    public var audioShareAccepts: Int { audioShareState.accepts }

    // MARK: Transport API (FakeShareTransport)

    func ownedFetchAudioShares(owner: String, token: ShareChangeToken?) throws -> AudioSharesChanges {
        try shareGate(.fetchAudioShares)
        guard audioZones.contains(owner) else { throw ShareTransportError.zoneMissing }
        let epoch = sharing.epochs[owner] ?? 0
        let incarnation = audioShareState.incarnations[owner] ?? 0
        var since = 0
        var complete = true
        if let token, let decoded = FakeShareToken.decode(token), decoded.kind == .audio, decoded.epoch == epoch,
           decoded.incarnation == incarnation {
            since = decoded.seq
            complete = false
        }
        var shares: [UUID: AudioShareState] = [:], deleted: [UUID] = []
        for (id, seq) in audioShareState.changed[owner] ?? [:] where seq > since {
            if let share = audioShareState.shares[owner]?[id] {
                shares[id] = Self.state(share, owner: owner, recordingID: id)
            } else if !complete {
                deleted.append(id)
            }
        }
        let next = FakeShareToken(kind: .audio, epoch: epoch, incarnation: incarnation,
                                  seq: audioShareState.seqs[owner] ?? 0).encoded
        return AudioSharesChanges(shares: shares, deleted: deleted.sorted { $0.uuidString < $1.uuidString },
                                  token: next, complete: complete)
    }

    /// Create-only: an existing share is returned as it is. `.notFound` without the blob in `Audio`.
    func ownedEnsureAudioShare(owner: String, recordingID: UUID) throws -> AudioShareState {
        try shareGate(.ensureAudioShare)
        guard audioZones.contains(owner), audioStore[owner]?[.audio]?[recordingID] != nil else {
            throw ShareTransportError.notFound
        }
        if let share = audioShareState.shares[owner]?[recordingID] {
            return Self.state(share, owner: owner, recordingID: recordingID)
        }
        if quotaFull { throw ShareTransportError.quotaExceeded }
        let url = audioShareState.links[owner]?[recordingID] ?? {
            audioShareState.urlCounter += 1
            let url = URL(string: Self.audioShareLinkPrefix + "\(audioShareState.urlCounter)")!
            audioShareState.links[owner, default: [:]][recordingID] = url
            return url
        }()
        let share = FakeRecordShare(url: url, participants: [:], identityUnreadable: false)
        audioShareState.shares[owner, default: [:]][recordingID] = share
        bumpAudioShare(owner: owner, recordingID: recordingID)
        return Self.state(share, owner: owner, recordingID: recordingID)
    }

    func ownedSetAudioParticipants(owner: String, recordingID: UUID, add: [ShareParticipantIdentity],
                                   remove: [ShareParticipantIdentity]) throws -> AudioShareState {
        try shareGate(.setAudioParticipants)
        guard var share = audioShareState.shares[owner]?[recordingID] else { throw ShareTransportError.notFound }
        let removeSet = Set(remove.map(\.userRecordName))
        let toAdd = add.map(\.userRecordName).filter { account in
            !removeSet.contains(account) && account != owner
                && (share.participants[account].map { $0.acceptance == .removed } ?? true)
        }
        // An unreadable identity cannot be matched, so nobody is removed by identity then.
        let toRemove = share.identityUnreadable ? [] : share.participants.keys.filter(removeSet.contains)
        guard !toAdd.isEmpty || !toRemove.isEmpty else { return Self.state(share, owner: owner, recordingID: recordingID) }
        for account in toAdd where !knownAccount(account) { throw ShareTransportError.notFound }
        if quotaFull { throw ShareTransportError.quotaExceeded }
        for account in toRemove {
            share.participants.removeValue(forKey: account)
        }
        let live = share.participants.filter { $0.value.acceptance != .removed }.count
        guard live + Set(toAdd).count <= audioShareState.participantLimit else {
            throw ShareTransportError.tooManyParticipants
        }
        for account in toAdd { share.participants[account] = FakeShareParticipant(acceptance: .pending, permission: .readOnly) }
        audioShareState.shares[owner]?[recordingID] = share
        bumpAudioShare(owner: owner, recordingID: recordingID)
        return Self.state(share, owner: owner, recordingID: recordingID)
    }

    /// Gone counts as done; the root stays.
    func ownedDeleteAudioShare(owner: String, recordingID: UUID) throws {
        try shareGate(.deleteAudioShare)
        dropAudioShare(owner: owner, recordingID: recordingID)
    }

    /// The link's share: pending → accepted; accepted → unchanged.
    func recipientAcceptAudioShare(account: String, url: URL, owner zone: SharedZoneID) throws {
        try shareGate(.acceptAudioShare)
        guard let (owner, id) = audioShareKey(url: url) else { throw ShareAcceptError.unavailable }
        guard owner != account else { throw ShareAcceptError.ownShare }
        guard owner == zone.ownerName, var share = audioShareState.shares[owner]?[id],
              let p = share.participants[account], p.acceptance != .removed else { throw ShareAcceptError.unavailable }
        guard p.acceptance != .accepted else { return }
        share.participants[account]?.acceptance = .accepted
        audioShareState.shares[owner]?[id] = share
        audioShareState.accepts += 1
        bumpAudioShare(owner: owner, recordingID: id)
    }

    /// `af.<id>` from the owner's `Audio` zone, as `account` reads it: its bytes (one byte flipped after
    /// `corruptNextShareDownload`) and descriptor.
    func recipientOwnerAudio(account: String, zone: SharedZoneID, recordingID: UUID) throws -> (Data, AudioDescriptor) {
        try shareGate(.downloadAudio)
        let owner = zone.ownerName
        let shares = audioShareState.shares[owner] ?? [:]
        guard shares.values.contains(where: { $0.participants[account]?.acceptance == .accepted }) else {
            throw ShareTransportError.zoneMissing
        }
        guard shares[recordingID]?.participants[account]?.acceptance == .accepted,
              let stored = audioStore[owner]?[.audio]?[recordingID], !stored.unreadable else {
            throw ShareTransportError.notFound
        }
        var data = stored.data
        if sharing.corruptDownloads.remove(recordingID) != nil, !data.isEmpty {
            let i = data.startIndex + data.count / 2
            data[i] ^= 0xFF
        }
        return (data, stored.descriptor)
    }

    /// `account` leaves every share of `owner`.
    func recipientLeaveAudioShares(account: String, owner: String) throws {
        try shareGate(.leaveAudioShares)
        for (id, share) in audioShareState.shares[owner] ?? [:] where share.participants[account] != nil {
            audioShareState.shares[owner]?[id]?.participants.removeValue(forKey: account)
            bumpAudioShare(owner: owner, recordingID: id)
        }
    }

    // MARK: Helpers

    /// The share of a recording goes (its root deleted, or the share deleted); its participants lose access.
    func dropAudioShare(owner: String, recordingID: UUID) {
        guard audioShareState.shares[owner]?.removeValue(forKey: recordingID) != nil else { return }
        bumpAudioShare(owner: owner, recordingID: recordingID)
    }

    /// Every share of `owner` goes with the `Audio` zone; the zone's feed starts again.
    func dropAllAudioShares(owner: String) {
        audioShareState.shares[owner] = nil
        audioShareState.changed[owner] = nil
        audioShareState.incarnations[owner, default: 0] += 1
    }

    private func bumpAudioShare(owner: String, recordingID: UUID) {
        audioShareState.seqs[owner, default: 0] += 1
        audioShareState.changed[owner, default: [:]][recordingID] = audioShareState.seqs[owner]
    }

    private func audioShareKey(url: URL) -> (String, UUID)? {
        for (owner, shares) in audioShareState.shares {
            for (id, share) in shares where share.url == url { return (owner, id) }
        }
        return nil
    }

    /// An account the fake knows: one with a database or a shared feed, listed on a zone share, or holding audio.
    private func knownAccount(_ account: String) -> Bool {
        hasDatabase(account) || sharing.feeds[account] != nil || audioStore[account] != nil
            || sharing.zones.values.contains { $0.values.contains { $0.share?.participants[account] != nil } }
    }

    /// The share as `AudioShareState` reports it: the owner first, then each participant by account.
    static func state(_ share: FakeRecordShare, owner: String, recordingID: UUID) -> AudioShareState {
        let first = ShareParticipantInfo(role: .owner, acceptance: .accepted, permission: .readWrite,
                                         identity: ShareParticipantIdentity(userRecordName: owner))
        let others = share.participants.sorted { $0.key < $1.key }.map {
            ShareParticipantInfo(role: .privateUser, acceptance: $0.value.acceptance, permission: $0.value.permission,
                                 identity: share.identityUnreadable ? nil : ShareParticipantIdentity(userRecordName: $0.key))
        }
        return AudioShareState(recordingID: recordingID, url: share.url, participants: [first] + others)
    }
}

/// The record-level audio shares of a `FakeCloud` (one stored property).
struct FakeAudioShareState {
    /// owner → recording → share.
    var shares: [String: [UUID: FakeCloud.FakeRecordShare]] = [:]
    /// owner → recording → sequence of its share's last change (a delete included).
    var changed: [String: [UUID: Int]] = [:]
    var seqs: [String: Int] = [:]
    /// owner → which creation of the `Audio` zone's feed this is.
    var incarnations: [String: Int] = [:]
    var urlCounter = 0
    /// owner → recording → its root's link, kept for every share made on it (`CKShare.URL` is stable per root).
    var links: [String: [UUID: URL]] = [:]
    var participantLimit = 100
    var accepts = 0
}
