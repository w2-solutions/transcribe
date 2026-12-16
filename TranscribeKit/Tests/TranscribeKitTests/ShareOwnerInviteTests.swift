import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// Inviting a contact by address (release 2, `contact-sharing-invite.md`; decision 5, "The link works only for the
    /// people you invited"): Apple is asked first, and with no Apple Account nothing is created, shared or sent; the
    /// person is added read-only to their own zone's share (`publicPermission` none), one person per zone, an accepted
    /// participant never replaced; the link holds the share's link and nothing else.
    @Suite("Sync: invite a contact")
    @MainActor
    struct ShareOwnerInviteTests {
        typealias F = OwnerFixture
        static let phone = InviteAddress.phone("+61 412 555 018")
        static let email = InviteAddress.email("Karan@Northside.build ")
        static let otherEmail = InviteAddress.email("karan.mehta@example.com")

        func karanVoice(_ f: OwnerFixture) throws -> UUID {
            try #require(try f.a.store.nameSpeaker(recordingID: f.r1, key: "S1", as: .newPerson(name: "Karan"),
                                                   remember: true).profileID)
        }

        func invite(_ f: OwnerFixture, _ address: InviteAddress, person: UUID? = nil, voice: UUID? = nil,
                    target: ShareTarget? = nil, level: ShareLevel = .transcript) async throws -> ContactInviteOutcome {
            try await f.a.sharing.inviteContact(ContactInvite(
                personID: person, label: "Karan", senderName: "Liam", voiceProfileID: voice,
                contactIdentifier: voice == nil ? nil : "contact-karan", target: target ?? .recording(f.r1),
                level: level, address: address))
        }

        func zone(_ person: UUID) -> String { ShareZoneName.zoneName(personID: person) }

        func liveParticipants(_ f: OwnerFixture, _ person: UUID) async -> [String: FakeCloud.FakeShareParticipant] {
            let share = await f.cloud.share(owner: F.account, zoneName: zone(person))
            return (share?.participants ?? [:]).filter { $0.value.acceptance != .removed }
        }

        @Test func noAppleAccountCreatesNothingAndSharesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let people = try f.a.store.people().count
            let rules = try f.a.store.shareRules().count
            let outcome = try await invite(f, Self.phone)
            #expect(outcome == .noAppleAccount)
            #expect(try f.a.store.people().count == people, "no person")
            #expect(try f.a.store.shareRules().count == rules, "no rule")
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty, "no zone, no share, no link")
        }

        @Test func anUnusableAddressIsNeverLookedUp() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            let outcome = try await invite(f, .email("karan"))
            #expect(outcome == .noAppleAccount)
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
        }

        @Test func invitesByAddressReadOnlyWithALinkThatHoldsTheShare() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.cloud.registerAppleAccount(.email("karan@northside.build"), account: F.recipient)
            let karan = try karanVoice(f)
            let outcome = try await invite(f, Self.email, voice: karan)
            guard case .invited(let person, let link) = outcome else {
                Issue.record("expected an invite, got \(outcome)"); return
            }
            // The person, linked to the voice; the voice has the contact on this device; the rule at the level.
            let p = try f.a.store.person(person)
            #expect(p.label == "Karan" && p.senderName == "Liam")
            #expect(p.linkedVoiceProfileID == karan)
            #expect(try f.a.store.profile(karan).contactIdentifier == "contact-karan")
            #expect(try f.a.store.effectiveShares(recordingID: f.r1)[person] == .transcript)
            // On the share pending and read-only; the share stays private.
            let share = try #require(await f.cloud.share(owner: F.account, zoneName: zone(person)))
            #expect(share.publicPermission == SharePermission.none)
            #expect(await liveParticipants(f, person) == [F.recipient: .init(acceptance: .pending, permission: .readOnly)])
            // The link is the w2solutions.ai form, and holds exactly the share's link.
            #expect(link.absoluteString.hasPrefix(InviteLink.base + "#"))
            #expect(InviteLink.shareURL(inviteLink: link) == share.url)
            // Pending is enough for copies to go, and the owner's status says Invited.
            await f.settleSharing()
            let names = await f.names(zone(person))
            #expect(names == ["info", f.xr(f.r1)])
            #expect(f.a.sharing.personStatus(personID: person) == .invited)
        }

        @Test func invitingAgainAtAnotherAddressReplacesThePendingParticipant() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.cloud.registerAppleAccount(Self.phone, account: "karan-old-account")
            await f.cloud.registerAppleAccount(Self.otherEmail, account: F.recipient)
            guard case .invited(let person, _) = try await invite(f, Self.phone) else {
                Issue.record("expected an invite"); return
            }
            #expect(await liveParticipants(f, person).keys.sorted() == ["karan-old-account"])
            let again = try await invite(f, Self.otherEmail, person: person, target: nil)
            guard case .invited(let samePerson, _) = again else { Issue.record("expected an invite, got \(again)"); return }
            #expect(samePerson == person, "the same person, not a second one")
            #expect(await liveParticipants(f, person).keys.sorted() == [F.recipient], "one person per zone")
            #expect(try f.a.store.people().filter { $0.label == "Karan" }.count == 1)
            await f.settleSharing()
            #expect(f.a.sharing.ownedZone(personID: person)?.problemRaw == nil, "never paused as changed outside")
        }

        @Test func anAcceptedParticipantIsNeverReplaced() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.cloud.registerAppleAccount(Self.email, account: F.recipient)
            await f.cloud.registerAppleAccount(Self.otherEmail, account: "someone-else")
            guard case .invited(let person, _) = try await invite(f, Self.email) else {
                Issue.record("expected an invite"); return
            }
            await f.cloud.acceptShare(participant: F.recipient, owner: F.account, zoneName: zone(person))
            let before = await f.cloud.share(owner: F.account, zoneName: zone(person))
            let outcome = try await invite(f, Self.otherEmail, person: person, target: nil)
            #expect(outcome == .alreadyPaired(personID: person))
            #expect(await f.cloud.share(owner: F.account, zoneName: zone(person)) == before, "nothing changed")
        }

        @Test func theSameAddressTwiceChangesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.cloud.registerAppleAccount(Self.email, account: F.recipient)
            guard case .invited(let person, let link) = try await invite(f, Self.email) else {
                Issue.record("expected an invite"); return
            }
            let before = await f.cloud.share(owner: F.account, zoneName: zone(person))
            // Another spelling of the same address finds the same account.
            let again = try await invite(f, .email("karan@northside.build"), person: person, target: nil)
            #expect(again == .invited(personID: person, link: link))
            #expect(await f.cloud.share(owner: F.account, zoneName: zone(person)) == before)
        }

        @Test func offlineChangesNothing() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.cloud.registerAppleAccount(Self.email, account: F.recipient)
            let people = try f.a.store.people().count
            await f.cloud.setNetworkDown(true)
            await #expect(throws: ShareTransportError.networkUnavailable) { _ = try await invite(f, Self.email) }
            #expect(try f.a.store.people().count == people)
            await f.cloud.setNetworkDown(false)
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
        }

        @Test func syncOffRefuses() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.cloud.registerAppleAccount(Self.email, account: F.recipient)
            try await f.a.sync.disable(removeCloudCopy: false)
            await #expect(throws: ShareTransportError.noAccount) { _ = try await invite(f, Self.email) }
            #expect(await f.cloud.shareZoneNames(owner: F.account).isEmpty)
        }

        @Test func aVoiceAlreadyLinkedToAContactKeepsIt() async throws {
            let f = try await F.make()
            defer { f.cleanup() }
            await f.cloud.registerAppleAccount(Self.email, account: F.recipient)
            let karan = try karanVoice(f)
            let voice = try f.a.store.profile(karan)
            voice.contactIdentifier = "contact-earlier"
            try f.a.store.context.save()
            _ = try await invite(f, Self.email, voice: karan)
            #expect(try f.a.store.profile(karan).contactIdentifier == "contact-earlier")
        }
    }
}
