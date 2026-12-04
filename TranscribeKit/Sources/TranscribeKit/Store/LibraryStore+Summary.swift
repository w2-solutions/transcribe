import Foundation
import SwiftData
import TranscribeCore

/// Writing a recording's summary (`summaries.md` "Writing"). One transaction, one save.
public extension LibraryStore {
    /// The device id stamped as a summary's `by.device` and the id of this device's `LibraryDevice` row: derived from
    /// this store's install id, nil when it is empty. Kept once known (sync asks for it on every projection); an empty
    /// install id (a locked Keychain before the first unlock) is asked again next time.
    var deviceRecordID: UUID? {
        if let cachedDeviceRecordID { return cachedDeviceRecordID }
        let id = DeviceRecordID.id(of: deviceIdentity)
        cachedDeviceRecordID = id
        return id
    }

    /// A compare-and-set write of a summary made on this device. It writes nothing and returns false when the stored
    /// `summaryData` is not `expected` (a summary arrived by sync while the model ran) or when the recording's current
    /// inputs hash is not `inputsHash` (the inputs changed during the job), or when the summary's own `by.inputs` is
    /// not `inputsHash` (its provenance would name other inputs than the ones it was checked against, and the planner
    /// and the sync merge read `by.inputs`). Otherwise, in one save, it writes the
    /// summary's JSON (limited, sorted keys), the automatic title from that JSON (nil for a declined result or a
    /// summary with no title, so a remake never leaves an old title behind), clears `summaryDeclinedHere`, rebuilds
    /// the search text so the automatic title is searchable at once, and returns true.
    ///
    /// Without the compare-and-set a local result would count as "local changed, server unchanged" and overwrite the
    /// summary that reached iCloud first.
    ///
    /// `inputsSource`, when given, is the `SummaryInputs.Source` that `inputsHash` was computed from (the summary
    /// jobs pass the one their job hashed off the main actor): when the recording's stored values still equal it, the
    /// inputs are unchanged without decoding the transcript here on the main actor; otherwise they are decoded and
    /// hashed as without it.
    @discardableResult
    func writeSummary(_ summary: RecordingSummary, recordingID: UUID, expected: Data?, inputsHash: String,
                      inputsSource: SummaryInputs.Source? = nil) throws -> Bool {
        guard summary.by.inputs == inputsHash else { return false }
        let r = try recording(recordingID)
        guard r.summaryData == expected else { return false }
        if let inputsSource, SummaryInputs.source(r) == inputsSource {
            // The very values the hash was made from: unchanged.
        } else {
            guard SummaryInputs.make(r).hash == inputsHash else { return false }
        }
        r.storeSummaryData(try summary.encode())
        r.summaryDeclinedHere = nil
        rebuildSearchText(r)
        automaticWriteDepth += 1
        defer { automaticWriteDepth -= 1 }
        try context.save()
        return true
    }

    /// Records that this device's model declined a retry of the recording's declined summary for `inputsHash` (the
    /// retry by another model, `summaries.md` "Declined summaries sync"): the declined result is not written, and the
    /// planner does not try this hash here again. Local only, one save. Nothing else changes.
    func markDeclinedHere(recordingID: UUID, inputsHash: String) throws {
        let r = try recording(recordingID)
        guard r.summaryDeclinedHere != inputsHash else { return }
        r.summaryDeclinedHere = inputsHash
        try context.save()
    }

    /// The finished recordings, newest first: what the summary jobs plan over.
    func readyRecordings() throws -> [Recording] {
        let ready = RecordingStage.ready.rawValue
        var d = FetchDescriptor<Recording>(predicate: #Predicate { $0.stageRaw == ready },
                                           sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        d.includePendingChanges = true
        return try context.fetch(d)
    }
}

public extension Recording {
    /// Stores summary bytes and the automatic title they give (`StoredSummary.autoTitle`: a ready summary's title
    /// only, so a declined, newer or unreadable value leaves none), writing only what changed. Every writer of
    /// `summaryData` goes through this, so the automatic title always matches the stored bytes.
    func storeSummaryData(_ data: Data?) {
        if summaryData != data { summaryData = data }
        let title = RecordingSummary.read(data).autoTitle
        if autoTitle != title { autoTitle = title }
    }
}
