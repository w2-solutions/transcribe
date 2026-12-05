import Foundation
import TranscribeKit

/// The fake cloud's audio blobs (`af.<id>` in each account's `Audio` zone or default zone, by `AudioPlace`) and the
/// controls tests use on them. `FakeAudioTransfer` is the only client. The blobs are outside the `Library` zone, so no
/// change feed, no `Library` zone delete and no `FakeTransport` sees them. An upload to `.audio` needs the account's
/// `Audio` zone (`ensureAudioZone`, or a test's `injectAudio(place: .audio)`).
///
/// Every request first fails `.networkUnavailable` while `setNetworkDown(true)` is on (checked by the transfer), then
/// takes an injected failure (`failNextAudio`) if one is waiting for its op and id.
extension FakeCloud {
    public struct StoredAudio: Sendable, Equatable {
        public var descriptor: AudioDescriptor
        public var data: Data
        public var created: Date
        /// Its encrypted fields cannot be read (after an encrypted-data reset).
        public var unreadable: Bool

        public init(descriptor: AudioDescriptor, data: Data, created: Date, unreadable: Bool = false) {
            self.descriptor = descriptor; self.data = data; self.created = created; self.unreadable = unreadable
        }
    }

    /// The operations `failNextAudio` and the audio hook name. `moveDelete` is `deleteLegacy` (the move's last step:
    /// a hook there sits between a move's upload and its legacy delete); `ensureZone` and `deleteZone` are the `Audio`
    /// zone's save and delete (their id is `audioListID`).
    public enum AudioOp: Sendable { case probe, probeFully, upload, download, delete, list, checkRecordings, moveDelete
        case ensureZone, deleteZone }

    /// The id the audio hook gets for a `.list` (a listing names no recording), and for the `Audio` zone's ops.
    public static let audioListID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    // MARK: Test controls

    /// The next metadata probe of `id` says `.unreadable` (the blob stays intact; `probeFully` still reads it).
    public func failProbeAsUnreadable(_ id: UUID) { unreadableProbes.insert(id) }

    /// An account's blobs in both places, by recording id (a blob in `Audio` stands for one in the default zone with
    /// the same id).
    public func audio(account: String) -> [UUID: StoredAudio] {
        (audioStore[account]?[.legacy] ?? [:]).merging(audioStore[account]?[.audio] ?? [:]) { _, audio in audio }
    }

    /// An account's blobs in one place.
    public func audio(account: String, place: AudioPlace) -> [UUID: StoredAudio] { audioStore[account]?[place] ?? [:] }

    /// Stores a blob as another device (or an earlier build, in the default zone) would, replacing one with the same
    /// id in that place. `.audio` (the default, where this build uploads) creates the account's `Audio` zone if needed;
    /// `.legacy` stands for an earlier build's upload, which the move job takes to `Audio`.
    public func injectAudio(account: String, _ descriptor: AudioDescriptor, data: Data, created: Date,
                            place: AudioPlace = .audio) {
        if place == .audio { audioZones.insert(account) }
        audioStore[account, default: [:]][place, default: [:]][descriptor.recordingID] =
            StoredAudio(descriptor: descriptor, data: data, created: created)
    }

    /// Makes one stored blob's encrypted fields unreadable (in one place only), as an encrypted-data reset would.
    public func setAudioUnreadable(account: String, _ id: UUID, place: AudioPlace) {
        audioStore[account]?[place]?[id]?.unreadable = true
    }

    /// Whether the account's `Audio` zone exists.
    public func audioZoneExists(account: String) -> Bool { audioZones.contains(account) }

    /// Takes an account's blob from `Audio` back to the default zone, bytes and descriptor unchanged (tests: a blob an
    /// earlier build uploaded). Its record-level share goes, as it would not exist on a default-zone blob. Returns
    /// whether there was one.
    @discardableResult
    public func moveAudioToLegacy(account: String, _ id: UUID) -> Bool {
        guard let stored = audioStore[account]?[.audio]?.removeValue(forKey: id) else { return false }
        audioStore[account, default: [:]][.legacy, default: [:]][id] = stored
        dropAudioShare(owner: account, recordingID: id)
        return true
    }

    /// Deletes an account's blob of `id` in both places and leaves its record-level share: a share left behind its root
    /// (CloudKit deleting a share with its root is not relied on; a stop between two requests). Returns whether there
    /// was a blob.
    @discardableResult
    public func removeAudioBlobLeavingShare(account: String, _ id: UUID) -> Bool {
        var removed = false
        for place in AudioPlace.allCases where audioStore[account]?[place]?.removeValue(forKey: id) != nil { removed = true }
        return removed
    }

    /// The account's `Audio` zone is deleted, as another device's Remove iCloud Copy would: every blob in it and every
    /// record-level share go.
    public func removeAudioZone(account: String) { dropAudioZone(account: account) }

    /// Uploads that would take an account's blobs past `bytes` fail `.quotaExceeded`; records are unaffected. nil = no
    /// limit. (`setQuotaFull(true)` also refuses every audio upload.)
    public func setAudioQuota(bytes: Int64?) { audioQuota = bytes }

    /// The next `op` on `id` throws `error` (for `.list`, the id is ignored: the next listing fails). An injected
    /// download failure first writes the first half of the blob (or nothing, when there is none) to the destination,
    /// as an interrupted transfer would. An injected upload failure stores nothing.
    public func failNextAudio(_ op: AudioOp, _ id: UUID, with error: AudioTransferError) {
        audioFailures[op, default: [:]][id] = error
    }

    /// The next download of `id` delivers the blob with one byte flipped; its descriptor is unchanged.
    public func corruptNextDownload(_ id: UUID) { corruptDownloads.insert(id) }

    /// The next upload of `id` is stored, then the call throws `.retryable` (the reply was lost).
    public func commitThenLoseReply(_ id: UUID) { lostReplies.insert(id) }

    /// Without the `recordName` index, `listAll` throws `.indexMissing`. On by default.
    public func setAudioIndexExists(_ on: Bool) { audioIndexExists = on }

    /// Awaited once per id of every audio request that reached the cloud, after the cloud handled it (a blob stored,
    /// read or deleted, or a failure decided) and before the call returns. A task cancelled by then throws
    /// `.cancelled` and the effect stays, as with a reply lost to a cancelled operation. A `.list` passes
    /// `audioListID`. nil removes it.
    public func setAudioHook(_ hook: (@Sendable (AudioOp, UUID) async -> Void)?) { audioHook = hook }

    /// The clock for blobs' creation dates (tests pass their `TestClock`).
    public func setNow(_ now: @escaping @Sendable () -> Date) { audioNow = now }

    /// How many `failNextAudio` failures a request has taken (thrown) so far.
    public var audioFailuresTaken: Int { injectedAudioFailuresTaken }

    /// How many blobs a delete has removed so far (a missing blob counts as deleted but is not counted here).
    public var audioDeletesDone: Int { audioBlobsDeleted }

    // MARK: Transfer API (FakeAudioTransfer)

    enum UploadReply: Sendable {
        case uploaded
        case alreadyThere(AudioDescriptor)
        /// Stored, but the reply is lost: the call throws `.retryable`.
        case lostReply
        case refused(AudioTransferError)
    }

    enum DownloadReply: Sendable {
        case delivered(Data, AudioDescriptor)
        case failed(AudioTransferError, partial: Data?)
    }

    var currentAudioHook: (@Sendable (AudioOp, UUID) async -> Void)? { audioHook }

    /// One place's answer for one id (a missing `Audio` zone holds nothing).
    private func presence(account: String, id: UUID, place: AudioPlace, forced: Bool) -> AudioPresence {
        guard let stored = audioStore[account]?[place]?[id] else { return .absent }
        return stored.unreadable || forced ? .unreadable : .present(stored.descriptor, place)
    }

    func audioProbe(account: String, ids: [UUID]) throws -> [UUID: AudioPresence] {
        for id in ids { if let error = takeAudioFailure(.probe, id) { throw error } }
        var out: [UUID: AudioPresence] = [:]
        for id in ids {
            let forced = unreadableProbes.remove(id) != nil
            out[id] = AudioPresence.preferred(presence(account: account, id: id, place: .audio, forced: forced),
                                              presence(account: account, id: id, place: .legacy, forced: forced))
        }
        return out
    }

    func audioProbeFully(account: String, id: UUID) throws -> AudioPresence {
        if let error = takeAudioFailure(.probeFully, id) { throw error }
        return AudioPresence.preferred(presence(account: account, id: id, place: .audio, forced: false),
                                       presence(account: account, id: id, place: .legacy, forced: false))
    }

    func audioRecordingRecordsExist(account: String, ids: [UUID]) throws -> Set<UUID> {
        for id in ids { if let error = takeAudioFailure(.checkRecordings, id) { throw error } }
        guard let found = recordingRecords(account: account, ids: ids) else { throw AudioTransferError.zoneMissing }
        return found
    }

    /// Create-only in `place`. A blob already there answers `.alreadyThere` with its descriptor (an unreadable one
    /// cannot be read back: `.refused(.other(code: 14))`, CloudKit's serverRecordChanged). `.audio` without the zone
    /// throws `.zoneMissing`. The quota counts both places.
    func audioUpload(account: String, data: Data, descriptor: AudioDescriptor, place: AudioPlace) throws -> UploadReply {
        let id = descriptor.recordingID
        if let error = takeAudioFailure(.upload, id) { throw error }
        if place == .audio, !audioZones.contains(account) { throw AudioTransferError.zoneMissing }
        var blobs = audioStore[account]?[place] ?? [:]
        if let existing = blobs[id] {
            return existing.unreadable ? .refused(.other(code: 14)) : .alreadyThere(existing.descriptor)
        }
        if quotaFull { return .refused(.quotaExceeded) }
        if let audioQuota {
            let used = (audioStore[account] ?? [:]).values.flatMap(\.values).reduce(Int64(0)) { $0 + Int64($1.data.count) }
            if used + Int64(data.count) > audioQuota { return .refused(.quotaExceeded) }
        }
        blobs[id] = StoredAudio(descriptor: descriptor, data: data, created: audioNow())
        audioStore[account, default: [:]][place] = blobs
        return lostReplies.remove(id) != nil ? .lostReply : .uploaded
    }

    /// From `place`. A missing blob is `.notFound`; an unreadable one cannot be delivered (`.other(code: 0)`).
    func audioDownload(account: String, id: UUID, place: AudioPlace) -> DownloadReply {
        let stored = audioStore[account]?[place]?[id]
        if let error = takeAudioFailure(.download, id) {
            return .failed(error, partial: stored.map { $0.data.prefix($0.data.count / 2) })
        }
        guard let stored else { return .failed(.notFound, partial: nil) }
        guard !stored.unreadable else { return .failed(.other(code: 0), partial: nil) }
        var data = stored.data
        if corruptDownloads.remove(id) != nil, !data.isEmpty {
            let i = data.startIndex + data.count / 2
            data[i] ^= 0xFF
        }
        return .delivered(data, stored.descriptor)
    }

    /// Both places, and each recording's record-level share. Missing blobs count as deleted. An injected failure on any
    /// id deletes nothing.
    func audioDelete(account: String, ids: [UUID]) throws {
        for id in ids { if let error = takeAudioFailure(.delete, id) { throw error } }
        for place in AudioPlace.allCases {
            guard var blobs = audioStore[account]?[place] else { continue }
            for id in ids where blobs.removeValue(forKey: id) != nil { audioBlobsDeleted += 1 }
            audioStore[account]?[place] = blobs
        }
        for id in ids { dropAudioShare(owner: account, recordingID: id) }
    }

    /// The default zone only (a move's last step). Missing blobs count as deleted.
    func audioDeleteLegacy(account: String, ids: [UUID]) throws {
        for id in ids { if let error = takeAudioFailure(.moveDelete, id) { throw error } }
        guard var blobs = audioStore[account]?[.legacy] else { return }
        for id in ids where blobs.removeValue(forKey: id) != nil { audioBlobsDeleted += 1 }
        audioStore[account]?[.legacy] = blobs
    }

    /// Both places: the default zone needs the `recordName` index, `Audio` (its change feed) does not.
    func audioList(account: String) throws -> [AudioListing] {
        if let error = audioFailures[.list]?.first?.value {
            audioFailures[.list] = nil
            injectedAudioFailuresTaken += 1
            throw error
        }
        guard audioIndexExists else { throw AudioTransferError.indexMissing }
        return AudioPlace.allCases.flatMap { place in
            (audioStore[account]?[place] ?? [:]).values
                .map { AudioListing(recordingID: $0.descriptor.recordingID, created: $0.created, place: place) }
        }.sorted { ($0.recordingID.uuidString, $0.place.rawValue) < ($1.recordingID.uuidString, $1.place.rawValue) }
    }

    func audioEnsureZone(account: String) throws {
        if let error = takeAudioFailure(.ensureZone, Self.audioListID) { throw error }
        audioZones.insert(account)
    }

    /// Already gone counts as done.
    func audioDeleteZone(account: String) throws {
        if let error = takeAudioFailure(.deleteZone, Self.audioListID) { throw error }
        dropAudioZone(account: account)
    }

    /// The `Audio` zone goes with every blob and share in it (tokens of its feed expire).
    func dropAudioZone(account: String) {
        let blobs = audioStore[account]?[.audio] ?? [:]
        audioBlobsDeleted += blobs.count
        audioStore[account]?[.audio] = nil
        audioZones.remove(account)
        dropAllAudioShares(owner: account)
    }

    private func takeAudioFailure(_ op: AudioOp, _ id: UUID) -> AudioTransferError? {
        let error = audioFailures[op]?.removeValue(forKey: id)
        if error != nil { injectedAudioFailuresTaken += 1 }
        return error
    }

    /// What a `Library` zone removal does to the blobs of one place.
    static func audio(_ blobs: [UUID: StoredAudio], afterZoneRemoval reason: ZoneDeletionReason) -> [UUID: StoredAudio] {
        switch reason {
        case .deleted: blobs
        case .purged: [:]
        case .encryptedDataReset: blobs.mapValues { var b = $0; b.unreadable = true; return b }
        }
    }
}
