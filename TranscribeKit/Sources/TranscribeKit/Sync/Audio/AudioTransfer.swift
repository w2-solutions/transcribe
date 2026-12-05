import Foundation

/// Moves `af.<id>` records outside the sync engine. Implemented by `CloudKitAudioTransfer` (TranscribeCloudKit) and
/// `FakeAudioTransfer` (TranscribeFakes). Every method throws `AudioTransferError` only and honours task cancellation.
///
/// A blob is in one of two places of the private database (`AudioPlace`): the custom zone `Audio`, where this build
/// uploads, and the default zone, where earlier builds did. Neither zone is seen by a sync engine (the engine is scoped
/// to `Library`), so only this protocol ever moves them (decision 1). Every metadata read looks in `Audio` first.
public protocol AudioTransfer: AnyObject, Sendable {
    /// Metadata only, never the asset. Any count (the implementation batches ≤ 200 ids per request). Looks in `Audio`
    /// first, then in the default zone for the ids not readable there; each answer is `AudioPresence.preferred` of the
    /// two. A missing `Audio` zone reads as absent there.
    func probe(_ ids: [UUID]) async throws -> [UUID: AudioPresence]
    /// One record with every key (the asset is fetched and its staged file discarded), in both places as `probe`
    /// looks. Used only to confirm a metadata probe's `.unreadable` before anything is deleted.
    func probeFully(_ id: UUID) async throws -> AudioPresence
    /// Which of `ids` have a `rec.<id>` record in the `Library` zone (metadata only, `desiredKeys = []`, ≤ 200 per
    /// request; per-record `unknownItem` = absent). Throws `.zoneMissing` when the zone is gone. Used only by the sweep.
    func recordingRecordsExist(_ ids: [UUID]) async throws -> Set<UUID>
    /// Create-only save of `af.<id>` from `file` (a staged copy the caller owns) in `place`. `.audio` throws
    /// `.zoneMissing` when the `Audio` zone is gone. `place` is temporary: until audio sync moves to `Audio` (M2) it
    /// passes `.legacy`; afterwards every upload goes to `Audio` and the argument goes.
    func upload(_ file: URL, descriptor: AudioDescriptor, to place: AudioPlace, options: AudioTransferOptions,
                progress: @escaping @Sendable (Double) -> Void) async throws -> AudioUploadOutcome
    /// Downloads `af.<id>` from `place` and moves the asset to `destination` before returning; returns the record's
    /// descriptor. A blob not in `place` is `.notFound` (a missing `Audio` zone too).
    func download(_ id: UUID, from place: AudioPlace, to destination: URL, options: AudioTransferOptions,
                  progress: @escaping @Sendable (Double) -> Void) async throws -> AudioDescriptor
    /// Deletes by id in both places, with each recording's record-level share `as.<id>` in `Audio` (one request per
    /// ≤ 200 ids per place, non-atomic). A missing record or a missing `Audio` zone counts as deleted.
    func delete(_ ids: [UUID]) async throws
    /// Deletes `af.<id>` in the default zone only (the last step of a move); a missing record counts as deleted.
    func deleteLegacy(_ ids: [UUID]) async throws
    /// Every `AudioFile` in both places with its creation date and place; eventually consistent. The default zone is
    /// listed by query (`.indexMissing` without its `recordName` index), `Audio` by its change feed (no index needed;
    /// a missing `Audio` zone lists nothing).
    func listAll() async throws -> [AudioListing]
    /// Saves the `Audio` zone (saving an existing zone changes nothing).
    func ensureAudioZone() async throws
    /// Deletes the `Audio` zone with every blob and every record-level share in it; a zone already gone counts as done.
    func deleteAudioZone() async throws
}
