import Foundation
import SwiftData
import Synchronization
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Audio in the `Audio` zone (one-copy design, M2): every upload goes there, audio an earlier build left in the
    /// default zone moves there by itself (the same bytes, the marker unchanged, the default-zone copy deleted only once
    /// the row says `Audio`), every stop in the middle of a move is repaired, a download that meets a move finds the
    /// other place, and sharing's demand goes first, even with Sync audio off.
    @Suite("Sync: audio zone")
    @MainActor
    struct SyncAudioZoneTests {
        typealias S = AudioScenario
        let account = "account-1"

        /// A device that records with the real AAC encoder, so its WAV is never the blob's bytes: a move on it must
        /// download the default-zone blob.
        func aacDevice(_ cloud: FakeCloud, _ clock: TestClock, _ name: String = "A") throws -> FakeDevice {
            try FakeDevice(name, cloud: cloud, channel: CaptureChannel.iphone, clock: clock, audio: true,
                           platform: .iPhone, encoder: AACAudioEncoder())
        }

        func cloudAndClock() async -> (FakeCloud, TestClock) {
            let cloud = FakeCloud()
            let clock = TestClock()
            await cloud.setNow { clock.date }
            return (cloud, clock)
        }

        /// As after an update from a build that stored audio in the default zone: each blob of `ids` goes back to the
        /// default zone (same bytes, same descriptor), every device's row forgets where it is, and the devices
        /// relaunch (not started: the caller starts them).
        func makeLegacy(_ cloud: FakeCloud, _ devices: [FakeDevice], _ ids: [UUID]) async throws {
            for id in ids { #expect(await cloud.moveAudioToLegacy(account: account, id)) }
            for d in devices {
                for id in ids {
                    guard let row = d.audio.audioRow(id), var f = row.audioFacts else { continue }
                    f.place = nil
                    row.audioFacts = f
                }
                try d.context.save()
                await d.relaunch()
            }
        }

        func marker(_ cloud: FakeCloud, _ id: UUID) async -> [String: SyncValue]? {
            await cloud.records(account: account)[SyncRecordID(type: .audio, entityID: id).recordName]
        }

        func uploadIDs(_ d: FakeDevice) async -> [UUID] {
            (await d.transfer?.calls ?? []).filter { $0.op == .upload }.map(\.id)
        }

        // MARK: A. New uploads

        @Test func newUploadsGoToTheAudioZone() async throws {
            let (cloud, _, a, b) = try await S.pair()
            defer { a.cleanup(); b.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await b.sync.enable()
            await settleAudio([a, b])
            #expect(Set(await cloud.audio(account: account, place: .audio).keys) == [id])
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
            #expect(await a.transfer?.calls.filter { $0.op == .upload }.map(\.place) == [.audio])
            #expect(await a.transfer?.audioZoneSaves == 1, "the zone is made once a launch, before the first upload")
            #expect(S.facts(a, id)?.place == .audio)
            // The other device reads `Audio` first and learns the place from its download.
            #expect(await b.transfer?.calls.filter { $0.op == .download }.map(\.place) == [.audio])
            #expect(S.facts(b, id)?.place == .audio)
            #expect(b.store.hasLocalAudio(try #require(b.recording(id))))
            await expectAudioConverged([a, b], complete: true)
        }

        // MARK: B. Moves

        @Test func legacyAudioMovesWithTheSameBytesAndTheMarkerUnchanged() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let id = try a.record([], audioSeconds: 3)
            await a.sync.enable()
            await settleAudio([a])
            let blob = try #require(await cloud.audio(account: account)[id])
            let markerBefore = try #require(await marker(cloud, id))
            try await makeLegacy(cloud, [a], [id])
            #expect(await cloud.audio(account: account, place: .audio).isEmpty)

            // The order in the cloud: the default-zone copy goes only after the same bytes are in `Audio`.
            let seen = Mutex<[String]>([])
            await cloud.setAudioHook { op, hookID in
                guard hookID == id else { return }
                switch op {
                case .download: seen.withLock { $0.append("download") }
                case .upload: seen.withLock { $0.append("upload") }
                case .moveDelete:
                    let there = await cloud.audio(account: "account-1", place: .audio)[id]
                    seen.withLock { $0.append(there?.data == blob.data ? "legacy delete after Audio" : "legacy delete before Audio") }
                default: break
                }
            }
            await a.sync.start()
            await settleAudio([a])
            await cloud.setAudioHook(nil)
            #expect(seen.withLock { $0 } == ["download", "upload", "legacy delete after Audio"])
            #expect(await a.transfer?.calls.map { "\($0.op) \($0.place)" } == ["download legacy", "upload audio"])
            let moved = try #require(await cloud.audio(account: account, place: .audio)[id])
            #expect(moved.data == blob.data)
            #expect(moved.descriptor == blob.descriptor)
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
            #expect(await marker(cloud, id) == markerBefore, "same bytes, same descriptor: the marker never changes")
            #expect(S.facts(a, id)?.place == .audio)
            #expect(S.facts(a, id)?.descriptor == blob.descriptor)
            // The staged copy is gone, and the local WAV untouched.
            #expect(try FileManager.default.contentsOfDirectory(atPath: a.paths.audioOutgoingDirectory.path).isEmpty)
            #expect(try #require(a.recording(id)).audioFileName == "\(id.uuidString).wav")
        }

        @Test func aMoveUsesAMatchingLocalM4AWithoutDownloading() async throws {
            let (cloud, _, a, b) = try await S.pair(aEncoder: AACAudioEncoder())
            defer { a.cleanup(); b.cleanup() }
            let id = try a.record([], audioSeconds: 3)
            await a.sync.enable()
            await b.sync.enable()
            await settleAudio([a, b])
            #expect(try #require(b.recording(id)).audioFileName == "\(id.uuidString).m4a")
            let blob = try #require(await cloud.audio(account: account)[id])
            try await makeLegacy(cloud, [a, b], [id])
            // B (the Mac) holds the downloaded `.m4a`, byte for byte the blob: it moves it with no download.
            await b.sync.start()
            await settleAudio([b])
            #expect(await b.transfer?.downloads == 0)
            #expect(await b.transfer?.calls.map { "\($0.op) \($0.place)" } == ["upload audio"])
            #expect(await cloud.audio(account: account, place: .audio)[id]?.data == blob.data)
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
            // A learns the place from its probe: nothing moves twice.
            await a.sync.start()
            await settleAudio([a, b])
            #expect(await a.transfer?.uploads == 0)
            #expect(await a.transfer?.downloads == 0)
            #expect(S.facts(a, id)?.place == .audio)
        }

        @Test func aMoveStoppedAfterItsUploadIsAdopted() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            let blob = try #require(await cloud.audio(account: account)[id])
            try await makeLegacy(cloud, [a], [id])
            a.audio.fault = { if $0 == .afterZoneMoveUploadBeforeRowSave { throw AudioFault() } }
            await a.sync.start()
            await settleAudio([a])
            #expect(a.audio.crashed)
            // Both copies: the default-zone one is never deleted before the row says `Audio`.
            #expect(await cloud.audio(account: account, place: .audio)[id]?.data == blob.data)
            #expect(await cloud.audio(account: account, place: .legacy)[id]?.data == blob.data)
            #expect(S.facts(a, id)?.place == .legacy)

            await a.relaunch()
            await a.sync.start()
            await settleAudio([a])
            // The probe finds it in `Audio`: adopted with no transfer, then the default-zone copy goes.
            #expect(await a.transfer?.uploads == 0)
            #expect(await a.transfer?.downloads == 0)
            #expect(await a.transfer?.legacyDeletes == 1)
            #expect(S.facts(a, id)?.place == .audio)
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
            #expect(await cloud.audio(account: account, place: .audio)[id]?.data == blob.data)
        }

        @Test func aStoppedMoveWhoseAudioCopyDiffersKeepsTheDefaultCopy() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            let blob = try #require(await cloud.audio(account: account)[id])
            try await makeLegacy(cloud, [a], [id])
            a.audio.fault = { if $0 == .afterZoneMoveUploadBeforeRowSave { throw AudioFault() } }
            await a.sync.start()
            await settleAudio([a])
            #expect(a.audio.crashed)
            // The `Audio` copy is now other bytes than the marker names.
            let other = Data("other bytes".utf8)
            var otherDescriptor = blob.descriptor
            otherDescriptor.sha256 = String(repeating: "f", count: 64)
            otherDescriptor.bytes = Int64(other.count)
            await cloud.injectAudio(account: account, otherDescriptor, data: other, created: clock.date, place: .audio)

            await a.relaunch()
            await a.sync.start()
            await settleAudio([a])
            #expect(await a.transfer?.legacyDeletes == 0)
            #expect(await cloud.audio(account: account, place: .legacy)[id]?.data == blob.data,
                    "the default-zone copy stays when the Audio copy does not match the marker")
        }

        @Test func aMoveStoppedBeforeTheLegacyDeleteIsSwept() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            let blob = try #require(await cloud.audio(account: account)[id])
            let markerBefore = try #require(await marker(cloud, id))
            try await makeLegacy(cloud, [a], [id])
            a.audio.fault = { if $0 == .afterZoneMoveRowSaveBeforeLegacyDelete { throw AudioFault() } }
            await a.sync.start()
            await settleAudio([a])
            #expect(a.audio.crashed)
            #expect(S.facts(a, id)?.place == .audio)
            #expect(await cloud.audio(account: account, place: .legacy)[id] != nil)

            await a.relaunch()
            await a.sync.start()
            await settleAudio([a])
            // The row says `Audio`, so nothing moves again; the default-zone copy waits for the sweep.
            #expect(await a.transfer?.uploads == 0)
            #expect(await cloud.audio(account: account, place: .legacy)[id] != nil)
            clock.advance(AudioPolicy.sweepInterval + 1)
            await a.sync.syncNow()
            await settleAudio([a])
            #expect(await a.transfer?.listings == 1)
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty, "the sweep deletes a default blob with a twin in Audio")
            #expect(await cloud.audio(account: account, place: .audio)[id]?.data == blob.data)
            #expect(await marker(cloud, id) == markerBefore)
        }

        // MARK: B. The move brake counts only failures

        /// A move skipped for low storage backs off but is no failure: after more skips than the brake allows, room
        /// comes back and the move runs in the same launch.
        @Test func storageSkipsNeverUseUpTheMoveBrake() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            try await makeLegacy(cloud, [a], [id])
            a.conditions.free = 0
            await a.sync.start()
            await a.audio.drain()
            for _ in 0..<AudioPolicy.maxMovesPerRecordingPerLaunch {
                a.audio.clearBackoff()
                await a.audio.drain()
            }
            #expect(await a.transfer?.downloads == 0, "no room: the move never downloads")
            #expect(S.facts(a, id)?.place == .legacy)

            a.conditions.free = nil
            a.audio.clearBackoff()
            await a.audio.drain()
            #expect(S.facts(a, id)?.place == .audio, "room again: it moves in the same launch")
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
        }

        /// A move pre-empted by work the user asked for counts nothing: pre-empted more often than the brake allows,
        /// it still runs in the same launch.
        @Test func preemptionsNeverUseUpTheMoveBrake() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            try await makeLegacy(cloud, [a], [id])
            let audio = a.audio
            let preempted = Mutex(0)
            let times = AudioPolicy.maxMovesPerRecordingPerLaunch + 1
            await cloud.setAudioHook { op, hookID in
                guard op == .download, hookID == id else { return }
                let again = preempted.withLock { n -> Bool in
                    guard n < times else { return false }
                    n += 1
                    return true
                }
                guard again else { return }
                await audio.preemptAutomatic()
            }
            await a.sync.start()
            await a.audio.drain()
            await cloud.setAudioHook(nil)
            #expect(preempted.withLock { $0 } == times)
            #expect(await a.transfer?.downloads == times + 1)
            #expect(S.facts(a, id)?.place == .audio, "pre-empted \(times) times, then moved in the same launch")
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
        }

        /// Real failures (a failed download, a download that does not match its record) still brake: after
        /// `maxMovesPerRecordingPerLaunch` of them the recording waits for a relaunch.
        @Test func realMoveFailuresStillBrake() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            try await makeLegacy(cloud, [a], [id])
            #expect(AudioPolicy.maxMovesPerRecordingPerLaunch == 3)
            await cloud.failNextAudio(.download, id, with: .other(code: 1))
            await a.sync.start()
            await a.audio.drain()
            await cloud.failNextAudio(.download, id, with: .other(code: 1))
            a.audio.clearBackoff()
            await a.audio.drain()
            await cloud.corruptNextDownload(id)
            a.audio.clearBackoff()
            await a.audio.drain()
            let tries = await a.transfer?.downloads
            #expect(tries == 3)

            a.audio.clearBackoff()
            await a.audio.drain()
            let after = await a.transfer?.downloads
            #expect(after == 3, "braked: no fourth try this launch")
            #expect(await a.transfer?.uploads == 0)
            #expect(S.facts(a, id)?.place == .legacy)

            await a.relaunch()
            await a.sync.start()
            await settleAudio([a])
            #expect(S.facts(a, id)?.place == .audio, "a relaunch lifts the brake")
        }

        /// Moves the send gate holds are logged with their count and the reason, once per change of either, never
        /// every loop turn; once they run nothing more is logged.
        @Test func movesThatWaitAreLoggedOncePerCountAndReason() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let first = try a.record([], audioSeconds: 2)
            let second = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            try await makeLegacy(cloud, [a], [first, second])
            typealias W = AudioSync.MoveWait
            a.conditions.network = .metered
            await a.sync.start()
            for _ in 0..<3 {
                await a.sync.syncNow()
                await a.audio.drain()
            }
            #expect(a.audio.moveWait == W(count: 2, reason: "network"))
            #expect(a.audio.moveWaitLines == 1, "logged once, not every loop turn")

            a.conditions.network = .unmetered
            a.conditions.lowPowerMode = true
            await a.audio.drain()
            #expect(a.audio.moveWait == W(count: 2, reason: "lowPower"))
            a.conditions.lowPowerMode = false
            a.audio.isBusy = { true }
            await a.audio.drain()
            #expect(a.audio.moveWait == W(count: 2, reason: "busy"))
            a.audio.isInFront = { false }
            await a.audio.drain()
            #expect(a.audio.moveWait == W(count: 2, reason: "notInFront"))
            #expect(a.audio.moveWaitLines == 4)

            a.audio.isInFront = { true }
            a.audio.isBusy = { false }
            await a.audio.drain()
            #expect(a.audio.moveWait == nil)
            #expect(a.audio.moveWaitLines == 4, "nothing logged once they run")
            #expect(S.facts(a, first)?.place == .audio && S.facts(a, second)?.place == .audio)
        }

        /// Settings' summary counts the moves left and why they wait, so the line is not "Audio up to date" and Sync
        /// Audio Now shows; with Sync audio off it counts only what sharing needs, as "Audio for sharing".
        @Test func theSummaryCountsMovesAndSharingsDemand() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let first = try a.record([], audioSeconds: 2)
            let second = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            try await makeLegacy(cloud, [a], [first, second])
            a.conditions.network = .metered
            await a.sync.start()
            await a.audio.drain()
            func line() -> String? { SyncCopy.audioStatusLine(a.audio.summary, platform: .iPhone) }
            #expect(a.audio.summary.movesLeft == 2 && a.audio.summary.uploadsLeft == 0)
            #expect(a.audio.summary.wait == .network, "Sync Audio Now shows for this wait")
            #expect(!a.audio.summary.sharingOnly)
            #expect(line() == "Audio waits for Wi-Fi · 2 recordings")
            a.conditions.network = .unmetered
            a.conditions.lowPowerMode = true
            a.audio.pump()
            #expect(line() == "Audio waits while Low Power Mode is on · 2 recordings")

            // Sync audio off: only sharing's demand counts.
            a.conditions.lowPowerMode = false
            a.conditions.network = .metered
            a.settings.syncAudio = false
            a.audio.settingChanged()
            #expect(!a.audio.summary.sharingOnly, "nothing asked: hidden")
            a.audio.addSharingDemand([first])
            #expect(a.audio.summary.sharingLeft == 1 && a.audio.summary.sharingOnly)
            #expect(a.audio.summary.wait == .network)
            #expect(line() == "Audio for sharing waits for Wi-Fi · 1 recording")

            // Sync Audio Now moves it on mobile data.
            a.audio.syncAudioNow()
            await a.audio.drain()
            #expect(a.audio.isInAudioZone(first) && !a.audio.isInAudioZone(second))
            #expect(a.audio.summary.sharingLeft == 0 && !a.audio.summary.sharingOnly && a.audio.summary.wait == nil)
        }

        @Test func theSweepKeepsADefaultBlobWhoseAudioTwinIsUnreadableOrDifferent() async throws {
            let (cloud, clock, a, _) = try await S.pair()
            defer { a.cleanup() }
            let unreadable = try a.record([], audioSeconds: 2)
            let different = try a.record([], audioSeconds: 2)
            let matching = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            // Each has a default-zone twin with the marker's bytes, as a move stopped before its last step leaves.
            for id in [unreadable, different, matching] {
                let blob = try #require(await cloud.audio(account: account, place: .audio)[id])
                await cloud.injectAudio(account: account, blob.descriptor, data: blob.data, created: blob.created,
                                        place: .legacy)
            }
            await cloud.setAudioUnreadable(account: account, unreadable, place: .audio)
            let other = Data("other bytes".utf8)
            var otherDescriptor = try #require(await cloud.audio(account: account, place: .audio)[different]).descriptor
            otherDescriptor.sha256 = String(repeating: "f", count: 64)
            otherDescriptor.bytes = Int64(other.count)
            await cloud.injectAudio(account: account, otherDescriptor, data: other, created: clock.date, place: .audio)
            clock.advance(AudioPolicy.sweepInterval + 1)
            await a.sync.syncNow()
            await settleAudio([a])
            #expect(await a.transfer?.listings == 1)
            let legacy = await cloud.audio(account: account, place: .legacy)
            #expect(legacy[unreadable] != nil, "an unreadable Audio twin never costs the default-zone copy")
            #expect(legacy[different] != nil, "an Audio twin with other bytes never costs the default-zone copy")
            #expect(legacy[matching] == nil, "a confirmed twin's default-zone copy goes")
            #expect(await cloud.audio(account: account, place: .audio)[matching] != nil)
        }

        // MARK: G. Downloads across both places

        @Test func aDownloadThatMeetsAMoveFindsTheAudioZoneAndDeletesNothing() async throws {
            let (cloud, _, a, b) = try await S.pair(aEncoder: AACAudioEncoder())
            defer { a.cleanup(); b.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            b.settings.syncAudio = false
            await a.sync.enable()
            await b.sync.enable()
            await settleAudio([a, b])
            #expect(S.facts(b, id)?.marker == .onServer)
            // B learnt the default zone before another device moved the blob to `Audio`.
            let row = try #require(b.audio.audioRow(id))
            var f = try #require(row.audioFacts)
            f.place = .legacy
            row.audioFacts = f
            try b.context.save()
            b.settings.syncAudio = true
            b.audio.settingChanged()
            await settleAudio([a, b])
            #expect(await b.transfer?.calls.filter { $0.op == .download }.map(\.place) == [.legacy, .audio])
            #expect(b.audio.notFoundMarkerDeletes == 0)
            #expect(await marker(cloud, id) != nil)
            #expect(Set(await cloud.audio(account: account, place: .audio).keys) == [id])
            #expect(S.facts(b, id)?.place == .audio)
            #expect(b.store.hasLocalAudio(try #require(b.recording(id))))
            #expect(await a.transfer?.options(.upload, id).count == 1, "uploaded once, never again")
        }

        @Test func aRowOfUnknownPlaceDownloadsFromTheDefaultZone() async throws {
            let (cloud, _, a, b) = try await S.pair(aEncoder: AACAudioEncoder())
            defer { a.cleanup(); b.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            // An earlier build's blob, in the default zone; B has never heard where it is.
            #expect(await cloud.moveAudioToLegacy(account: account, id))
            await b.sync.enable()
            await settleAudio([b])
            #expect(await b.transfer?.calls.filter { $0.op == .download }.map(\.place) == [.audio, .legacy])
            #expect(b.store.hasLocalAudio(try #require(b.recording(id))))
            #expect(b.audio.notFoundMarkerDeletes == 0)
            #expect(await marker(cloud, id) != nil)
            // B then moves it with the copy it holds, with no second download.
            #expect(await b.transfer?.downloads == 2)
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
            #expect(Set(await cloud.audio(account: account, place: .audio).keys) == [id])
        }

        @Test func absenceInBothPlacesStillDeletesTheMarker() async throws {
            let (cloud, _, a, b) = try await S.pair(aEncoder: AACAudioEncoder())
            defer { a.cleanup(); b.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            b.settings.syncAudio = false
            await a.sync.enable()
            await b.sync.enable()
            await settleAudio([a, b])
            try await cloud.audioDelete(account: account, ids: [id])   // lost from both places
            b.settings.syncAudio = true
            b.audio.settingChanged()
            await b.audio.drain()
            #expect(b.audio.notFoundMarkerDeletes == 1)
            await settleAudio([a, b])
            // The holder sees no marker and uploads again, to `Audio`; B then downloads it.
            #expect(await a.transfer?.options(.upload, id).count == 2)
            #expect(Set(await cloud.audio(account: account, place: .audio).keys) == [id])
            #expect(await marker(cloud, id) != nil)
            #expect(b.store.hasLocalAudio(try #require(b.recording(id))))
        }

        // MARK: J. Deleting a recording

        @Test func deletingARecordingDeletesShareAndBothBlobsBeforeTheMarker() async throws {
            let (cloud, _, a, b) = try await S.pair()
            defer { a.cleanup(); b.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await b.sync.enable()
            await settleAudio([a, b])
            let blob = try #require(await cloud.audio(account: account)[id])
            // A default-zone twin (a move stopped before its last step) and a record-level share on the blob.
            await cloud.injectAudio(account: account, blob.descriptor, data: blob.data, created: blob.created, place: .legacy)
            _ = try await cloud.ownedEnsureAudioShare(owner: account, recordingID: id)
            let markerAtDelete = Mutex<[Bool]>([])
            await cloud.setAudioHook { op, hookID in
                guard op == .delete, hookID == id else { return }
                let present = await cloud.records(account: "account-1")[SyncRecordID(type: .audio, entityID: id).recordName] != nil
                markerAtDelete.withLock { $0.append(present) }
            }
            try a.store.delete(id: id)
            await settleAudio([a, b])
            await cloud.setAudioHook(nil)
            #expect(markerAtDelete.withLock { $0 }.first == true, "both blobs and the share go while the marker is still there")
            #expect(await cloud.audio(account: account, place: .audio).isEmpty)
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
            #expect(await cloud.audioShare(owner: account, recordingID: id) == nil)
            #expect(await marker(cloud, id) == nil)
        }

        // MARK: P. Remove iCloud Copy

        @Test func removeICloudCopyDeletesTheAudioZone() async throws {
            let (cloud, clock, a, b) = try await S.pair()
            defer { a.cleanup(); b.cleanup() }
            let id = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await b.sync.enable()
            await settleAudio([a, b])
            _ = try await cloud.ownedEnsureAudioShare(owner: account, recordingID: id)
            // An earlier build's blob this device knows nothing of, still in the default zone.
            let other = UUID()
            await cloud.injectAudio(account: account, S.descriptor(other), data: Data("RIFF".utf8), created: clock.date,
                                    place: .legacy)
            let libraryAtZoneDelete = Mutex<[Bool]>([])
            await cloud.setAudioHook { op, _ in
                guard op == .deleteZone else { return }
                let library = await cloud.zoneExists(account: "account-1")
                libraryAtZoneDelete.withLock { $0.append(library) }
            }
            try await a.sync.disable(removeCloudCopy: true)
            await cloud.setAudioHook(nil)
            // The `Audio` zone goes first (with its share), and once more after the `Library` zone.
            #expect(libraryAtZoneDelete.withLock { $0 } == [true, false])
            #expect(await !cloud.audioZoneExists(account: account))
            #expect(await cloud.audioShares(owner: account).isEmpty)
            #expect(await cloud.audio(account: account).isEmpty)
            #expect(!(await cloud.zoneExists(account: account)))
            #expect(a.store.hasLocalAudio(try #require(a.recording(id))), "local audio is never touched")
            #expect(b.store.hasLocalAudio(try #require(b.recording(id))))
        }

        // MARK: A. A missing `Audio` zone

        @Test func anUploadMeetingAMissingAudioZoneRecreatesItOnlyWithLibrary() async throws {
            let (cloud, _, a, _) = try await S.pair()
            defer { a.cleanup() }
            let first = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            #expect(await a.transfer?.audioZoneSaves == 1)
            // Another device deleted the `Audio` zone; `Library` is still there: made again, uploaded once more.
            await cloud.removeAudioZone(account: account)
            let second = try a.record([], audioSeconds: 2)
            await settleAudio([a])
            #expect(await a.transfer?.audioZoneSaves == 2)
            #expect(await a.transfer?.recordingChecks == 1)
            #expect(await cloud.audio(account: account, place: .audio)[second] != nil)
            #expect(await a.transfer?.options(.upload, second).count == 2)
            _ = first

            // Both zones gone (a removal under way, not yet seen by a sync round): the zone is not made again.
            a.audio.isBusy = { true }
            let third = try a.record([], audioSeconds: 2)
            await settle([a])
            #expect(a.stateRow(SyncRecordID(type: .recording, entityID: third))?.systemFields != nil)
            await cloud.removeAudioZone(account: account)
            await cloud.removeZone(account: account, reason: .deleted)
            a.audio.isBusy = { false }
            await a.audio.drain()
            #expect(await a.transfer?.options(.upload, third).count == 1)
            #expect(await a.transfer?.audioZoneSaves == 2, "no Audio zone without Library")
            #expect(await !cloud.audioZoneExists(account: account))
            #expect(await cloud.audio(account: account, place: .audio)[third] == nil)
        }

        // MARK: M. Sharing's demand

        @Test func sharingDemandUploadsAndMovesWithSyncAudioOff() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let legacy = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            try await makeLegacy(cloud, [a], [legacy])
            a.settings.syncAudio = false
            let fresh = try a.record([], audioSeconds: 2)
            let placed = Mutex<[UUID]>([])
            a.audio.onAudioPlaced = { id in placed.withLock { $0.append(id) } }
            await a.sync.start()
            await settleAudio([a])
            // Sync audio off: nothing uploads or moves by itself.
            #expect(await a.transfer?.uploads == 0)
            #expect(await cloud.audio(account: account, place: .audio).isEmpty)
            #expect(!a.audio.isInAudioZone(legacy))

            a.audio.addSharingDemand([fresh, legacy])
            await settleAudio([a])
            #expect(Set(await cloud.audio(account: account, place: .audio).keys) == [fresh, legacy])
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
            #expect(await marker(cloud, fresh) != nil, "the marker is written as usual")
            #expect(a.audio.isInAudioZone(fresh) && a.audio.isInAudioZone(legacy))
            #expect(Set(placed.withLock { $0 }) == [fresh, legacy])
            #expect(!a.settings.syncAudio)
        }

        @Test func syncAudioOffNeverDownloadsForDemand() async throws {
            let (cloud, _, a, b) = try await S.pair(aEncoder: AACAudioEncoder())
            defer { a.cleanup(); b.cleanup() }
            let inAudio = try a.record([], audioSeconds: 2)
            let old = try a.record([], audioSeconds: 2)
            b.settings.syncAudio = false
            await a.sync.enable()
            await b.sync.enable()
            await settleAudio([a, b])
            // `old` goes back to the default zone; A, its holder, is not running audio sync now.
            #expect(await cloud.moveAudioToLegacy(account: account, old))
            a.settings.syncAudio = false
            a.audio.settingChanged()
            b.audio.addSharingDemand([inAudio, old])
            await settleAudio([a, b])
            // B moves `old` (the bytes pass through its staging folder only) and never downloads either for playback.
            #expect(await b.transfer?.calls.filter { $0.op == .download }.map(\.place) == [.legacy])
            #expect(!b.store.hasLocalAudio(try #require(b.recording(inAudio))))
            #expect(!b.store.hasLocalAudio(try #require(b.recording(old))))
            #expect(try FileManager.default.contentsOfDirectory(atPath: b.paths.audioOutgoingDirectory.path).isEmpty)
            #expect(Set(await cloud.audio(account: account, place: .audio).keys) == [inAudio, old])
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
        }

        @Test func demandGoesFirst() async throws {
            let (cloud, clock) = await cloudAndClock()
            let a = try aacDevice(cloud, clock)
            defer { a.cleanup() }
            let legacy = try a.record([], audioSeconds: 2)
            await a.sync.enable()
            await settleAudio([a])
            // Three more, oldest first, their transcripts on the server and their audio waiting.
            a.audio.isBusy = { true }
            clock.advance(60)
            let wanted = try a.record([], audioSeconds: 2)
            clock.advance(60)
            let middle = try a.record([], audioSeconds: 2)
            clock.advance(60)
            let newest = try a.record([], audioSeconds: 2)
            await settle([a])
            try await makeLegacy(cloud, [a], [legacy])
            a.audio.addSharingDemand([wanted, legacy])
            await a.sync.start()
            await settleAudio([a])
            // Sharing's upload, then its move, then the rest newest first.
            #expect(await uploadIDs(a) == [wanted, legacy, newest, middle])
            #expect(Set(await cloud.audio(account: account, place: .audio).keys) == [legacy, wanted, middle, newest])
            #expect(await cloud.audio(account: account, place: .legacy).isEmpty)
        }
    }
}
