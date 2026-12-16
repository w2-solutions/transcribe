import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The spaces store's writes on two fake devices (`spaces.md` "Store API"): each one's save queues the changed
    /// `Folder`, `Recording` and `VoiceProfile` records as tag writes do, so creating a space, its order, rules and
    /// people, a recording's space and deleting the space (recordings and people kept) all reach the other device.
    /// Two devices making a space of the same name end with one, holding both devices' recordings. (`Testing.Tag`
    /// shadows the `Tag` alias here, so the tests say `Folder`.)
    @Suite("Sync: spaces from the store")
    @MainActor
    struct SpacesSyncTests {
        private func folder(_ d: FakeDevice, _ id: UUID) -> Folder? { try? d.store.folder(id) }
        private func profile(_ d: FakeDevice, _ id: UUID) -> VoiceProfile? { try? d.store.profile(id) }

        @Test func everySpaceWriteReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let rules = SpaceRules(filingDeviceIDs: ["device-a"], claudeCanRead: false)
            let club = try t.a.store.createSpace(name: "Footy club")
            let reno = try t.a.store.createSpace(name: "Renovation")
            try t.a.store.reorderSpaces([reno, club])
            try t.a.store.setRules(rules, forSpace: club)
            try t.a.store.setPeople([t.karan], inSpace: club)
            try t.a.store.setSpace(club, for: t.r1, byHand: true)
            try t.a.store.setSpace(club, for: t.r2, byHand: false)
            await t.settleBoth()

            for d in t.devices {
                #expect(try d.store.spaces().map(\.id) == [reno, club], "\(d.name)")
                #expect(folder(d, club)?.kind == .space && folder(d, club)?.spaceRules == rules, "\(d.name)")
                #expect(folder(d, reno)?.spaceOrder == 0 && folder(d, club)?.spaceOrder == 1, "\(d.name)")
                #expect(profile(d, t.karan)?.tagIDs == [club], "\(d.name)")
                #expect(d.recording(t.r1)?.spaceID == club && d.recording(t.r1)?.isSpaceSetByHand == true, "\(d.name)")
                #expect(d.recording(t.r2)?.spaceID == club && d.recording(t.r2)?.spaceSetByHand == false, "\(d.name)")
                #expect(try d.store.spaceCounts()[club] == SpaceCounts(recordings: 2, people: 1), "\(d.name)")
            }
            expectConverged(t.devices)

            // B deletes it: A keeps both recordings (no space, not by hand) and Karan (without the space).
            try t.b.store.deleteSpace(id: club)
            await t.settleBoth()
            for d in t.devices {
                #expect(folder(d, club) == nil, "\(d.name)")
                #expect(try d.store.spaces().map(\.id) == [reno], "\(d.name)")
                for r in [t.r1, t.r2] {
                    #expect(d.recording(r) != nil, "\(d.name)")
                    #expect(d.recording(r)?.spaceID == nil && d.recording(r)?.spaceSetByHand == false, "\(d.name)")
                }
                #expect(profile(d, t.karan)?.tagIDs == [], "\(d.name)")
                #expect(profile(d, t.karan) != nil, "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// Both devices make "Footy club" before either sees the other's; after the same-name repair there is one space,
        /// the older, holding both recordings and both devices' people, the same on both devices.
        @Test func twoDevicesMakingTheSameSpaceEndWithOne() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let first = try t.a.store.createSpace(name: "Footy club")
            try t.a.store.setSpace(first, for: t.r1, byHand: true)
            try t.a.store.setPeople([t.karan], inSpace: first)
            t.a.clock.advance(1)   // A's is the older
            let second = try t.b.store.createSpace(name: "footy club")
            try t.b.store.setSpace(second, for: t.r2, byHand: false)
            try t.b.store.setPeople([t.liam], inSpace: second)
            await t.settleBoth()
            await t.settleBoth()

            for d in t.devices {
                #expect(try d.store.spaces().map(\.id) == [first], "\(d.name)")
                #expect(d.recording(t.r1)?.spaceID == first && d.recording(t.r1)?.isSpaceSetByHand == true, "\(d.name)")
                #expect(d.recording(t.r2)?.spaceID == first && d.recording(t.r2)?.isSpaceSetByHand == false, "\(d.name)")
                #expect(profile(d, t.karan)?.tagIDs == [first], "\(d.name)")
                #expect(profile(d, t.liam)?.tagIDs == [first], "\(d.name)")
            }
            expectConverged(t.devices)
        }
    }
}
