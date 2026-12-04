import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// What Settings → Sharing and the privacy wording read from `ShareOwnerCoordinator` follows every change by itself
/// (`sharing-ui-status.md` "Built (M22)"): `peopleSharedWithCount` and `sharesAudio` are recounted after the owner's
/// own actions, local changes the flush finds and settled rounds, and `revision` bumps when a person, rule, tag or
/// ready recording changed, here or on another device, so a stale level menu never applies a level the owner already
/// withdrew elsewhere. No test here calls `refreshShareCounts()` itself.
@Suite("Sharing UI: owner view state")
@MainActor
struct ShareOwnerViewStateTests {
    /// Each owner action recounts: a new rule (0 → 1), Not shared (1 → 0), a person with no rules (no change), an
    /// audio-level tag, and Stop Sharing with sync on and with sync off.
    @Test func theOwnersActionsRecount() async throws {
        let f = try await OwnerFixture.make()
        defer { f.cleanup() }
        let owner = f.a.sharing
        #expect(owner.peopleSharedWithCount == 0 && !owner.sharesAudio)

        try owner.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript)
        #expect(owner.peopleSharedWithCount == 1 && !owner.sharesAudio)
        try owner.setShare(personID: f.sam, target: .recording(f.r3), level: nil)
        #expect(owner.peopleSharedWithCount == 0)

        let jo = try owner.createPerson(label: "Jo", senderName: "Liam")
        #expect(owner.peopleSharedWithCount == 0, "a person with nothing shared is not counted")
        try owner.setShare(personID: jo, target: .tag(f.work), level: .audio)
        #expect(owner.peopleSharedWithCount == 1 && owner.sharesAudio)
        try owner.setShare(personID: f.sam, target: .recording(f.r1), level: .summary)
        #expect(owner.peopleSharedWithCount == 2)

        // Stop Sharing with sync on: the person goes at once (the pass deletes the zone later).
        try await owner.stopSharing(personID: f.sam)
        #expect(owner.peopleSharedWithCount == 1)

        // Stop Sharing with sync off: the zone is deleted first, then the person.
        try await f.a.sync.disable(removeCloudCopy: false)
        try await owner.stopSharing(personID: jo)
        #expect(owner.peopleSharedWithCount == 0 && !owner.sharesAudio)
    }

    /// A rule set through the store (as the Library's own screens will) and an untag are found by the flush
    /// (`noteLocalChanges`), which recounts and redraws.
    @Test func localChangesThroughTheFlushRecount() async throws {
        let f = try await OwnerFixture.make()
        defer { f.cleanup() }
        let owner = f.a.sharing
        let before = owner.revision
        try f.a.store.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
        await settle([f.a])
        #expect(owner.peopleSharedWithCount == 1)
        #expect(owner.revision > before, "the index changed: the views redraw")

        let tagged = owner.revision
        try f.a.store.setTags(recordingID: f.r1, tagIDs: [])
        try f.a.store.setTags(recordingID: f.r2, tagIDs: [])
        await settle([f.a])
        #expect(owner.peopleSharedWithCount == 0, "nothing is tagged Work any more")
        #expect(owner.revision > tagged)
    }

    /// A person and a rule made on the iPhone reach the Mac's coordinator through a sync round: its count and
    /// `revision` change with no action on the Mac, and a person deleted on the iPhone reads as gone there.
    @Test func changesFromAnotherDeviceRedrawTheViews() async throws {
        let f = try await OwnerFixture.make()
        defer { f.cleanup() }
        let mac = f.b.sharing
        // No share pass runs on the Mac here (a pass bumps `revision` for its own reasons), and the changes arrive as a
        // push's round (Sync Now would clear the backoff, which bumps it too): what redraws is the index.
        mac.removing = true
        func arrive() async {
            await settle([f.a])
            await f.b.sync.remoteChangeNotified()
        }
        let start = mac.revision
        #expect(mac.person(f.sam) != nil && mac.peopleSharedWithCount == 0)

        let priya = try f.a.sharing.createPerson(label: "Priya", senderName: "Liam")
        await arrive()
        #expect(mac.revision > start, "a person added on the other device redraws Settings → Sharing")
        #expect(mac.people().map(\.label).contains("Priya"))

        let added = mac.revision
        try f.a.sharing.setShare(personID: f.sam, target: .tag(f.work), level: .transcript)
        await arrive()
        #expect(mac.revision > added)
        #expect(mac.peopleSharedWithCount == 1)
        #expect(mac.index()?.targets(personID: f.sam).tags.map(\.level) == [.transcript])

        // The owner withdraws Work on the iPhone: the Mac's level menu reads Not shared, so picking a level there is
        // a new share, never a raise of what was withdrawn.
        let shared = mac.revision
        try f.a.sharing.setShare(personID: f.sam, target: .tag(f.work), level: nil)
        await arrive()
        #expect(mac.revision > shared)
        #expect(mac.index()?.targets(personID: f.sam).tags.isEmpty == true && mac.peopleSharedWithCount == 0)

        try await f.a.sharing.stopSharing(personID: priya)
        await arrive()
        #expect(mac.person(priya) == nil, "the person detail closes when the person is deleted elsewhere")
    }

    /// A settled round with nothing new leaves `revision` alone (the views do not redraw every 60 s check).
    @Test func aQuietRoundDoesNotRedraw() async throws {
        let f = try await OwnerFixture.make()
        defer { f.cleanup() }
        try f.a.sharing.setShare(personID: f.sam, target: .recording(f.r3), level: .transcript)
        await f.settleSharing()
        let mac = f.b.sharing
        mac.removing = true   // no pass: only the recount may touch `revision`
        mac.roundSettled()
        let settled = mac.revision
        mac.roundSettled()
        mac.roundSettled()
        #expect(mac.revision == settled)
    }
}
