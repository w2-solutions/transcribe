import Foundation
import SwiftData

/// A whole store as the records it would upload (§8.2), for fakes and tests: the UI-test sync scenarios build a
/// library on a throwaway "other device" store and put its records in a `FakeCloud`. The app never calls this.
public enum SyncSnapshot {
    /// Every syncable entity (ready recordings and their speakers, every profile, sample, negative, folder, group
    /// label, dictation word, person, share rule and received summary), parents first, without system fields.
    @MainActor public static func records(_ context: ModelContext) throws -> [SyncRecord] {
        let projector = RecordProjector(context: context)
        let order: [SyncRecordType] = [.folder, .profile, .recording, .speaker, .sample, .negative, .groupLabel, .dictationWord,
                                       .sharePerson, .shareRule, .receivedSummary]
        var out: [SyncRecord] = []
        for type in order {
            let entities = try projector.all(type).filter(\.isSyncable)
            out += entities.map { RecordProjector.record($0) }.sorted { $0.id.recordName < $1.id.recordName }
        }
        return out
    }

    /// Every `LibraryDevice` row as the record its own device sends (the fake scenarios put another device's record in
    /// iCloud this way; a real device only ever sends its own), by record name, without system fields. Each device is
    /// taken to sync with the account its copy of the choices belongs to (V10), so `choices` is in the record unless
    /// that copy has no account.
    @MainActor public static func deviceRecords(_ context: ModelContext) throws -> [SyncRecord] {
        try context.fetch(FetchDescriptor<LibraryDevice>())
            .map { RecordProjector.record(.device($0, isLocal: true, account: $0.choicesAccount)) }
            .sorted { $0.id.recordName < $1.id.recordName }
    }
}
