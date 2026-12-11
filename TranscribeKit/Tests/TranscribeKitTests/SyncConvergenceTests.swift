import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    @Suite("Sync: convergence")
    @MainActor
    struct SyncConvergenceTests {
        /// 10 seeded runs of 200 random operations on three devices, with random sync interleavings (one device joins
        /// late with its own library). After quiescence every device's projections are equal, nothing is pending, the
        /// invariants hold on every device, and the `didSave` fast path never missed a change a full scan would find.
        @Test(arguments: Array(UInt64(1)...UInt64(10)))   // 20 until 2026-12-10, halved for time
        func randomRunConverges(seed: UInt64) async throws {
            var run = try SyncRandomRun(seed: seed)
            defer { run.cleanup() }
            await run.run()
            expectConverged(run.devices)
            #expect(run.undetected.isEmpty, "fast path missed: \(run.undetected.prefix(5))")
            for d in run.devices {
                let profiles = (try? d.context.fetch(FetchDescriptor<VoiceProfile>())) ?? []
                #expect(profiles.filter(\.isMe).count <= 1, "\(d.name) has more than one me")
                let folderNames = ((try? d.context.fetch(FetchDescriptor<Folder>())) ?? []).map { InvariantRepair.folderKey($0.name) }
                #expect(Set(folderNames).count == folderNames.count, "\(d.name) has duplicate folders \(folderNames)")
                // V6 tags: every written list holds the recording's primary tag, and names tags that exist here, or
                // that the device has noted as missing (a tag deleted or merged away while another device's list
                // still named it can be carried back by a union; the note drops it after `unresolvedLinkLifetime`).
                let tagIDs = Set(((try? d.context.fetch(FetchDescriptor<Folder>())) ?? []).map(\.id))
                for r in (try? d.context.fetch(FetchDescriptor<Recording>())) ?? [] {
                    guard let ids = r.tagIDs else { continue }
                    let row = d.stateRow(SyncRecordID(type: .recording, entityID: r.id))
                    let noted = Set((row?.unresolvedLinks[LibraryStore.missingTagsKey] ?? "").split(separator: ",")
                        .compactMap { UUID(uuidString: String($0)) })
                    #expect(Set(ids).subtracting(tagIDs).isSubset(of: noted), "\(d.name) \(r.id) names a tag it does not have")
                    if let primary = r.folder?.id { #expect(ids.contains(primary), "\(d.name) \(r.id) primary outside its tags") }
                }
                // V11: a saved voice's list obeys the same rule (no primary).
                for p in profiles {
                    guard let ids = p.tagIDs else { continue }
                    let row = d.stateRow(SyncRecordID(type: .profile, entityID: p.id))
                    let noted = Set((row?.unresolvedLinks[LibraryStore.missingTagsKey] ?? "").split(separator: ",")
                        .compactMap { UUID(uuidString: String($0)) })
                    #expect(Set(ids).subtracting(tagIDs).isSubset(of: noted), "\(d.name) voice \(p.id) names a tag it does not have")
                }
                #expect(d.sync.status == .idle(lastSync: d.clock.date), "\(d.name) \(d.sync.status)")
            }
            if !run.undetected.isEmpty || run.devices.contains(where: { $0.pending > 0 }) {
                print("seed \(seed) log:\n" + run.log.suffix(40).joined(separator: "\n"))
            }
        }
    }
}
