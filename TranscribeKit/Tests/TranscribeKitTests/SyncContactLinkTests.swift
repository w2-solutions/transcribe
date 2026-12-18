import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// A voice's contact link across devices (schema V12, `contact-sync.md`). A is an iPhone, B a Mac, each with its own
    /// Contacts: the same people under other identifiers on B, Karan Mehta's number written another way and without
    /// his email. Linking, unlinking and relinking on one device reach the other through the voice's fingerprints
    /// (`contactKeys`); each device keeps its own `contactIdentifier`, which never syncs.
    @Suite("Sync: contact links (V12)")
    @MainActor
    struct SyncContactLinkTests {
        static let account = "account-1"

        /// B's address book: the canvas people under B's own identifiers; Karan Mehta has only "0412 555 018".
        static func macPeople() -> [ContactCard] {
            FakeContacts.canvasPeople.map { card in
                var copy = card
                copy.identifier = "mac-" + card.identifier
                if card.identifier == FakeContacts.ID.karanMehta {
                    copy.phones = [ContactAddress(label: "mobile", value: "0412 555 018")]
                    copy.emails = []
                }
                return copy
            }
        }

        struct Harness {
            let t: TwoDevices
            let bookA: ContactBook
            let bookB: ContactBook
            let contactsA: FakeContacts
            let contactsB: FakeContacts
        }

        /// Both devices with Contacts, reconciling after every fetch as the app does.
        private func make(macPeople: [ContactCard] = SyncContactLinkTests.macPeople(),
                          macAuthorization: ContactsAuthorization = .full) async throws -> Harness {
            let t = try await TwoDevices.make()
            let contactsA = FakeContacts()
            let contactsB = FakeContacts(people: macPeople, authorization: macAuthorization)
            let bookA = ContactBook(access: contactsA, store: t.a.store)
            let bookB = ContactBook(access: contactsB, store: t.b.store)
            t.a.sync.onFetchFinished = { [weak bookA] in bookA?.reconcile() }
            t.b.sync.onFetchFinished = { [weak bookB] in bookB?.reconcile() }
            return Harness(t: t, bookA: bookA, bookB: bookB, contactsA: contactsA, contactsB: contactsB)
        }

        private func profile(_ d: FakeDevice, _ id: UUID) -> VoiceProfile? { try? d.store.profile(id) }

        private func server(_ t: TwoDevices, _ id: UUID) async throws -> SyncRecord {
            try #require(await t.cloud.record(account: Self.account,
                                              recordName: SyncRecordID(type: .profile, entityID: id).recordName))
        }

        @Test func aLinkMadeOnOneDeviceFindsTheSamePersonOnTheOther() async throws {
            let h = try await make()
            defer { h.t.cleanup() }
            try h.bookA.link(FakeContacts.ID.karanMehta, toProfile: h.t.karan)
            _ = try h.t.a.sync.detector.flush()   // a save is marked for sending only when the detector reads it
            #expect(h.t.a.pending == 1, "the voice, for its fingerprints")
            await h.t.settleBoth()

            #expect(profile(h.t.a, h.t.karan)?.contactIdentifier == FakeContacts.ID.karanMehta)
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == "mac-" + FakeContacts.ID.karanMehta,
                    "B's own Karan Mehta, matched by his number alone")
            #expect(h.bookB.card(for: try #require(profile(h.t.b, h.t.karan)))?.fullName == "Karan Mehta")
            #expect(profile(h.t.b, h.t.liam)?.contactIdentifier == nil)

            // What iCloud holds: the fingerprints only, never the identifier or a readable detail.
            let record = try await server(h.t, h.t.karan)
            #expect(record.fields["contactIdentifier"] == nil)
            let keys = try #require(record.fields["contactKeys"]?.stringsValue)
            #expect(keys == ContactKeys.make(FakeContacts.canvasPeople[0]))
            for value in keys {
                #expect(!value.contains("karan") && !value.contains("412555018") && !value.contains("mac-"))
            }
            expectConverged(h.t.devices)
        }

        @Test func unlinkingOnEitherDeviceUnlinksBoth() async throws {
            let h = try await make()
            defer { h.t.cleanup() }
            try h.bookA.link(FakeContacts.ID.karanMehta, toProfile: h.t.karan)
            await h.t.settleBoth()
            try h.bookB.unlink(profile: h.t.karan)
            await h.t.settleBoth()
            #expect(profile(h.t.a, h.t.karan)?.contactIdentifier == nil)
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == nil)
            #expect(profile(h.t.a, h.t.karan)?.contactKeys == [])
            #expect(try await server(h.t, h.t.karan).fields["contactKeys"] == .strings([SyncSchema.noTagsMarker]))
            expectConverged(h.t.devices)
        }

        @Test func relinkingToSomeoneElseMovesTheOtherDeviceToo() async throws {
            let h = try await make()
            defer { h.t.cleanup() }
            try h.bookA.link(FakeContacts.ID.karanMehta, toProfile: h.t.karan)
            await h.t.settleBoth()
            try h.bookA.link(FakeContacts.ID.karanSingh, toProfile: h.t.karan)
            await h.t.settleBoth()
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == "mac-" + FakeContacts.ID.karanSingh)

            // Moving the contact to another voice clears the first voice's link everywhere.
            try h.bookA.link(FakeContacts.ID.karanSingh, toProfile: h.t.liam)
            await h.t.settleBoth()
            #expect(profile(h.t.b, h.t.liam)?.contactIdentifier == "mac-" + FakeContacts.ID.karanSingh)
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == nil)
            #expect(profile(h.t.a, h.t.karan)?.contactKeys == [])
            expectConverged(h.t.devices)
        }

        /// Someone who is not in this device's Contacts: nothing is linked, and Contacts is not read again at every
        /// fetch, only when it changes; then the link is found.
        @Test func aPersonMissingHereIsLinkedOnceTheyAreAdded() async throws {
            let everyoneButKaran = Self.macPeople().filter { $0.familyName != "Mehta" }
            let h = try await make(macPeople: everyoneButKaran)
            defer { h.t.cleanup() }
            try h.bookA.link(FakeContacts.ID.karanMehta, toProfile: h.t.karan)
            await h.t.settleBoth()
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == nil)
            let reads = h.contactsB.everyContactReads
            #expect(reads >= 1)
            await h.t.b.sync.syncNow()
            #expect(h.contactsB.everyContactReads == reads, "an unresolved link is not looked for at every fetch")

            h.contactsB.people.append(Self.macPeople()[0])
            h.contactsB.onChange?()
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == "mac-" + FakeContacts.ID.karanMehta)
            #expect(h.t.b.pending == 0, "a link found here syncs nothing")
            expectConverged(h.t.devices)
        }

        /// A link made before V12 (or by Invite, or carried by a merge) has no fingerprints: the first reconcile on the
        /// device that holds it writes them once, so it reaches the other device.
        @Test func aLinkFromBeforeTheUpdateReachesTheOtherDevice() async throws {
            let h = try await make()
            defer { h.t.cleanup() }
            try h.t.a.store.setContact(FakeContacts.ID.priyaNair, forProfile: h.t.liam)
            #expect(h.t.a.pending == 0, "the identifier alone never syncs")
            #expect(h.bookA.reconcile())
            #expect(profile(h.t.a, h.t.liam)?.contactKeys == ContactKeys.make(FakeContacts.canvasPeople[3]))
            await h.t.settleBoth()
            #expect(profile(h.t.b, h.t.liam)?.contactIdentifier == "mac-" + FakeContacts.ID.priyaNair)
            #expect(!h.bookA.reconcile(), "written once")
            expectConverged(h.t.devices)
        }

        /// Without access nothing is read and nothing is asked: the link waits until the user allows Contacts there.
        @Test func noAccessReadsNothingUntilAllowed() async throws {
            let h = try await make(macAuthorization: .notDetermined)
            defer { h.t.cleanup() }
            try h.bookA.link(FakeContacts.ID.karanMehta, toProfile: h.t.karan)
            await h.t.settleBoth()
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == nil)
            #expect(h.contactsB.everyContactReads == 0 && h.contactsB.requests == 0)
            _ = await h.bookB.requestAccess()
            #expect(profile(h.t.b, h.t.karan)?.contactIdentifier == "mac-" + FakeContacts.ID.karanMehta)
            expectConverged(h.t.devices)
        }

        /// Merging two people: the survivor takes the merged voice's fingerprints only when it has no link of its own.
        @Test func aMergeCarriesTheFingerprintsToAnUnlinkedSurvivor() async throws {
            let h = try await make()
            defer { h.t.cleanup() }
            try h.bookA.link(FakeContacts.ID.karanMehta, toProfile: h.t.karan)
            let karan = try #require(profile(h.t.a, h.t.karan)), liam = try #require(profile(h.t.a, h.t.liam))
            let keys = karan.contactKeys
            try h.t.a.store.carryV11Links(from: karan, into: liam)
            #expect(liam.contactKeys == keys && liam.contactIdentifier == FakeContacts.ID.karanMehta)

            liam.contactKeys = ["p:" + String(repeating: "0", count: 32)]
            liam.contactIdentifier = "own"
            try h.t.a.store.carryV11Links(from: karan, into: liam)
            #expect(liam.contactKeys == ["p:" + String(repeating: "0", count: 32)], "a survivor's own link wins")
        }
    }
}
