import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The fields the redesign adds to schema V11 (`schema-v11.md`) on two fake devices: a space's kind, order and rules
    /// (`Folder`), a recording's space (`Recording`), Discard Voice (`Speaker`) and a person's voice (`SharePerson`).
    /// Each is an added field in a group of its own: nil is unknown and never sent, a value (a clear included) reaches
    /// the other device, a record without the field never clears it, an older build's save keeps it, the catch-up
    /// `"spaces.v11"` brings what a build before V11 dropped, and a voice's `contactIdentifier` never syncs.
    /// (`Testing.Tag` shadows the `Tag` alias here, so the tests say `Folder`.)
    @Suite("Sync: V11 space, discard and voice fields")
    @MainActor
    struct SyncSpaceFieldsTests {
        static let account = "account-1"

        // MARK: Helpers

        private func folder(_ d: FakeDevice, _ id: UUID) -> Folder? { try? d.store.folder(id) }
        private func person(_ d: FakeDevice, _ id: UUID) -> SharePerson? { try? d.store.person(id) }
        private func profile(_ d: FakeDevice, _ id: UUID) -> VoiceProfile? { try? d.store.profile(id) }
        /// r2's unnamed stranger.
        private func stranger(_ d: FakeDevice, _ t: TwoDevices) -> RecordingSpeaker? { d.recording(t.r2)?.speaker("S2") }

        private func server(_ t: TwoDevices, _ type: SyncRecordType, _ id: UUID) async throws -> SyncRecord {
            try #require(await t.cloud.record(account: Self.account, recordName: SyncRecordID(type: type, entityID: id).recordName))
        }

        /// In stored order: `encoded()` sorts the device ids, so the rules read back sorted.
        static let rules = SpaceRules(filingDeviceIDs: ["device-a", "device-b"], claudeCanRead: false)

        /// On A: "Work" made a space (order 1, rules), r1 filed in it by hand, r2's stranger discarded, and Sam linked to
        /// Karan. Returns the space's and Sam's ids.
        private func writeEverything(_ t: TwoDevices) throws -> (space: UUID, sam: UUID) {
            let space = try t.a.store.createTag(name: "Work")
            let f = try #require(folder(t.a, space))
            f.kind = .space
            f.spaceOrder = 1
            f.spaceRules = Self.rules
            try #require(t.a.recording(t.r1)).setSpace(space, byHand: true)
            try #require(stranger(t.a, t)).markDiscarded(at: Date(timeIntervalSince1970: 1_765_000_000))
            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            try #require(person(t.a, sam)).linkedVoiceProfileID = t.karan
            try t.a.context.save()
            return (space, sam)
        }

        private func expectEverything(_ t: TwoDevices, space: UUID, sam: UUID,
                                      sourceLocation: SourceLocation = #_sourceLocation) {
            for d in t.devices {
                let f = folder(d, space)
                #expect(f?.kind == .space && f?.spaceOrder == 1 && f?.spaceRules == Self.rules, "\(d.name)",
                        sourceLocation: sourceLocation)
                #expect(d.recording(t.r1)?.spaceID == space && d.recording(t.r1)?.spaceSetByHand == true, "\(d.name)",
                        sourceLocation: sourceLocation)
                #expect(d.recording(t.r2)?.spaceID == nil && d.recording(t.r2)?.spaceSetByHand == nil, "\(d.name)",
                        sourceLocation: sourceLocation)
                #expect(stranger(d, t)?.isDiscarded == true, "\(d.name)", sourceLocation: sourceLocation)
                #expect(person(d, sam)?.linkedVoiceProfileID == t.karan, "\(d.name)", sourceLocation: sourceLocation)
            }
        }

        // MARK: Hashes

        /// Rows without the fields hash exactly as a V10 build agreed: none of the new groups, whether a field is missing
        /// or null; a value adds only its own group.
        @Test func rowsWithoutTheFieldsHashAsBefore() {
            typealias G = SyncSchema.Group
            let folder: [String: SyncValue] = ["name": .string("Work"), "createdAt": .dateMillis(1), "sv": .int(1)]
            let before = SyncSchema.hashes(folder, type: .folder)
            #expect(Set(before.keys) == [G.name, G.meta])
            #expect(SyncSchema.hashes(folder.merging(["kind": .null, "spaceOrder": .null, "spaceRules": .null]) { $1 },
                                      type: .folder) == before)
            let written: [(String, SyncValue, String)] = [("kind", .string("space"), G.kind),
                                                          ("spaceOrder", .int(Int64(0)), G.spaceOrder),
                                                          ("spaceRules", .bytes(SpaceRules().encoded()), G.spaceRules)]
            for (field, value, group) in written {
                let h = SyncSchema.hashes(folder.merging([field: value]) { $1 }, type: .folder)
                #expect(h[group] != nil && h.filter { $0.key != group } == before, "\(field)")
            }

            let person: [String: SyncValue] = ["label": .string("Sam"), "senderName": .string("Liam"), "createdAt": .dateMillis(1),
                                               "sv": .int(1)]
            let p = SyncSchema.hashes(person, type: .sharePerson)
            #expect(p[G.voice] == nil)
            #expect(SyncSchema.hashes(person.merging(["voiceProfileID": .null]) { $1 }, type: .sharePerson) == p)
            #expect(SyncSchema.hashes(person.merging(["voiceProfileID": .string(UUID().uuidString)]) { $1 },
                                      type: .sharePerson)[G.voice] != nil)

            let speaker: [String: SyncValue] = ["key": .string("S1"), "label": .string("unnamed"), "sv": .int(1)]
            let s = SyncSchema.hashes(speaker, type: .speaker)
            #expect(s[G.discard] == nil)
            #expect(SyncSchema.hashes(speaker.merging(["discardedAt": .dateMillis(0)]) { $1 }, type: .speaker)[G.discard] != nil)

            let recording: [String: SyncValue] = ["title": .string("Standup"), "sv": .int(1)]
            let r = SyncSchema.hashes(recording, type: .recording)
            #expect(r[G.space] == nil)
            #expect(SyncSchema.hashes(recording.merging(["spaceID": .null, "spaceSetByHand": .null]) { $1 }, type: .recording) == r)
            #expect(SyncSchema.hashes(recording.merging(["spaceSetByHand": .int(0)]) { $1 }, type: .recording)[G.space] != nil)
        }

        /// The projector: never written is null (not sent); a recording taken out of its space projects the cleared id;
        /// an undone discard and an unlinked person project their values.
        @Test func theProjectorWritesTheClearsAsValues() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let r = try #require(t.a.recording(t.r1))
            #expect(RecordProjector.fields(.recording(r))["spaceID"] == .null)
            #expect(RecordProjector.fields(.recording(r))["spaceSetByHand"] == .null)
            r.setSpace(nil, byHand: false)
            #expect(RecordProjector.fields(.recording(r))["spaceID"] == .string(SyncSchema.clearedID.uuidString))
            #expect(RecordProjector.fields(.recording(r))["spaceSetByHand"] == .int(0))

            let s = try #require(stranger(t.a, t))
            s.undoDiscard()
            #expect(s.discardedAt == nil, "a voice never discarded stays nil")
            s.markDiscarded(at: Date(timeIntervalSince1970: 1_765_000_000))
            s.undoDiscard()
            #expect(s.discardedAt == RecordingSpeaker.discardUndone && !s.isDiscarded)
            #expect(RecordProjector.fields(.speaker(s))["discardedAt"] == .dateMillis(0))

            let sam = try t.a.store.createPerson(label: "Sam", senderName: "Liam")
            let p = try #require(person(t.a, sam))
            p.linkedVoiceProfileID = nil
            #expect(p.voiceProfileID == nil, "a person never linked stays nil")
            p.linkedVoiceProfileID = t.karan
            p.linkedVoiceProfileID = nil
            #expect(p.voiceProfileID == SharePerson.unlinkedVoice && p.linkedVoiceProfileID == nil)
            #expect(RecordProjector.fields(.sharePerson(p))["voiceProfileID"] == .string(SyncSchema.clearedID.uuidString))
        }

        // MARK: Two devices

        @Test func everyFieldReachesTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let (space, sam) = try writeEverything(t)
            await t.settleBoth()
            expectEverything(t, space: space, sam: sam)
            #expect(try await server(t, .folder, space).fields["kind"] == .string("space"))
            #expect(try await server(t, .folder, space).fields["spaceOrder"] == .int(1))
            #expect(try await server(t, .folder, space).fields["spaceRules"] == .bytes(Self.rules.encoded()))
            #expect(try await server(t, .recording, t.r1).fields["spaceID"] == .string(space.uuidString))
            #expect(try await server(t, .recording, t.r1).fields["spaceSetByHand"] == .int(1))
            #expect(try await server(t, .sharePerson, sam).fields["voiceProfileID"] == .string(t.karan.uuidString))
            expectConverged(t.devices)
        }

        /// Taking a recording out of its space, undoing a discard and unlinking a person are values, so each reaches the
        /// other device.
        @Test func clearsReachTheOtherDevice() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let (space, sam) = try writeEverything(t)
            await t.settleBoth()
            // B makes the clears this time.
            try #require(t.b.recording(t.r1)).setSpace(nil, byHand: true)
            try #require(stranger(t.b, t)).undoDiscard()
            try #require(person(t.b, sam)).linkedVoiceProfileID = nil
            let f = try #require(folder(t.b, space))
            f.kind = .tag
            f.spaceRules = SpaceRules()
            try t.b.context.save()
            await t.settleBoth()
            for d in t.devices {
                #expect(d.recording(t.r1)?.spaceID == nil && d.recording(t.r1)?.isSpaceSetByHand == true, "\(d.name)")
                #expect(stranger(d, t)?.isDiscarded == false && stranger(d, t)?.discardedAt == RecordingSpeaker.discardUndone,
                        "\(d.name)")
                #expect(person(d, sam)?.linkedVoiceProfileID == nil && person(d, sam)?.voiceProfileID == SharePerson.unlinkedVoice,
                        "\(d.name)")
                #expect(folder(d, space)?.kind == .tag && folder(d, space)?.kindRaw == "tag", "\(d.name)")
                #expect(folder(d, space)?.spaceRules == SpaceRules() && folder(d, space)?.spaceRulesData != nil, "\(d.name)")
            }
            #expect(try await server(t, .recording, t.r1).fields["spaceID"] == .string(SyncSchema.clearedID.uuidString))
            expectConverged(t.devices)
        }

        /// The device saving last wins a group both changed (no clock decides): A and B file r1 in different spaces.
        @Test func theDeviceSavingLastWinsTheSpace() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try t.a.store.createTag(name: "Work")
            let home = try t.a.store.createTag(name: "Home")
            for id in [work, home] { try #require(folder(t.a, id)).kind = .space }
            try t.a.context.save()
            await t.settleBoth()
            try #require(t.a.recording(t.r1)).setSpace(work, byHand: true)
            try t.a.context.save()
            try #require(t.b.recording(t.r1)).setSpace(home, byHand: true)
            try t.b.context.save()
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()   // B meets A's save, keeps its own and sends it
            await t.settleBoth()
            for d in t.devices { #expect(d.recording(t.r1)?.spaceID == home, "\(d.name)") }
            expectConverged(t.devices)
        }

        /// Decision 2 across devices: a device filing a recording (say an iPhone offline, at a naming) after another
        /// device put it in a space by hand never wins the conflict, though it saves last. Before the fix the filing
        /// device kept its own value (`.keepLocal`) and moved the recording out of the space chosen by hand.
        @Test func aHandChoiceBeatsAnotherDevicesFilingThatSavesLast() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let work = try t.a.store.createTag(name: "Work")
            let home = try t.a.store.createTag(name: "Home")
            for id in [work, home] { try #require(folder(t.a, id)).kind = .space }
            try t.a.context.save()
            await t.settleBoth()
            try #require(t.a.recording(t.r1)).setSpace(work, byHand: true)
            try t.a.context.save()
            try #require(t.b.recording(t.r1)).setSpace(home, byHand: false)
            try t.b.context.save()
            await t.a.sync.syncNow()
            await t.b.sync.syncNow()   // B meets A's hand choice: it takes it rather than sending its filing
            await t.settleBoth()
            for d in t.devices {
                #expect(d.recording(t.r1)?.spaceID == work, "\(d.name)")
                #expect(d.recording(t.r1)?.isSpaceSetByHand == true, "\(d.name)")
            }
            expectConverged(t.devices)
        }

        /// A build before V11 saving the records again (it sets only the fields it knows) keeps every V11 field.
        @Test func anOlderBuildResavingTheRecordsNeverClearsTheFields() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let (space, sam) = try writeEverything(t)
            await t.settleBoth()
            let older: [(SyncRecordType, UUID, String, SyncValue, [String])] = [
                (.folder, space, "name", .string("Work 2"), ["kind", "spaceOrder", "spaceRules"]),
                (.recording, t.r1, "title", .string("Standup 2"), ["spaceID", "spaceSetByHand"]),
                (.speaker, try #require(stranger(t.a, t)).id, "nameSnapshot", .null, ["discardedAt"]),
                (.sharePerson, sam, "label", .string("Sam 2"), ["voiceProfileID"]),
            ]
            for (type, id, field, value, dropped) in older {
                var fields = try await server(t, type, id).fields
                for name in dropped { fields.removeValue(forKey: name) }
                fields[field] = value
                await t.cloud.injectUpdate(account: Self.account, SyncRecord(id: SyncRecordID(type: type, entityID: id), fields: fields))
            }
            await t.settleBoth()
            expectEverything(t, space: space, sam: sam)
            for d in t.devices {
                #expect(folder(d, space)?.name == "Work 2" && d.recording(t.r1)?.title == "Standup 2", "\(d.name)")
                #expect(person(d, sam)?.label == "Sam 2", "\(d.name)")
            }
            #expect(try await server(t, .folder, space).fields["kind"] == .string("space"))
            #expect(try await server(t, .recording, t.r1).fields["spaceID"] == .string(space.uuidString))
            expectConverged(t.devices)
        }

        /// A record without the fields at all (a build before V11 creating it from scratch, as after re-joining) is
        /// unknown, never a clear: a device that holds the values keeps them and sends them back.
        @Test func aRecordWithoutTheFieldsNeverClearsThem() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            let (space, sam) = try writeEverything(t)
            await t.settleBoth()
            let created: [(SyncRecordType, UUID, String, SyncValue, [String])] = [
                (.folder, space, "createdAt", .dateMillis(1_700_000_000_000), ["kind", "spaceOrder", "spaceRules"]),
                (.recording, t.r1, "title", .string("Standup 2"), ["spaceID", "spaceSetByHand"]),
                (.speaker, try #require(stranger(t.a, t)).id, "nameSnapshot", .null, ["discardedAt"]),
                (.sharePerson, sam, "label", .string("Sam 2"), ["voiceProfileID"]),
            ]
            for (type, id, field, value, dropped) in created {
                var fields = try await server(t, type, id).fields
                for name in dropped { fields.removeValue(forKey: name) }
                fields[field] = value
                await t.cloud.inject(account: Self.account, SyncRecord(id: SyncRecordID(type: type, entityID: id), fields: fields))
            }
            await t.settleBoth()
            expectEverything(t, space: space, sam: sam)
            #expect(try await server(t, .folder, space).fields["spaceRules"] == .bytes(Self.rules.encoded()))
            #expect(try await server(t, .recording, t.r1).fields["spaceSetByHand"] == .int(1))
            #expect(try await server(t, .sharePerson, sam).fields["voiceProfileID"] == .string(t.karan.uuidString))
            expectConverged(t.devices)
        }

        /// `VoiceProfile.contactIdentifier` is local only: setting it queues nothing, it never reaches the server or the
        /// other device, and a fetch never clears it.
        @Test func aVoicesContactIdentifierNeverSyncs() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            try #require(profile(t.a, t.karan)).contactIdentifier = "contact-on-a"
            try t.a.context.save()
            #expect(t.a.pending == 0)
            // B changes the voice, so A fetches it again.
            try t.b.store.setProfileColour(profileID: t.karan, slot: 3)
            await t.settleBoth()
            #expect(profile(t.a, t.karan)?.contactIdentifier == "contact-on-a")
            #expect(profile(t.a, t.karan)?.colourSlot == 3)
            #expect(profile(t.b, t.karan)?.contactIdentifier == nil)
            let record = try await server(t, .profile, t.karan)
            #expect(record.fields["contactIdentifier"] == nil)
            #expect(!record.fields.values.contains(.string("contact-on-a")))
            expectConverged(t.devices)
        }

        // MARK: The catch-up

        /// B fetched everything on a build before V11, which dropped the fields, with bases that agree, so no later fetch
        /// brings them. After the update the `"spaces.v11"` catch-up refetches folders, speakers and people, then reads
        /// only the space of B's recordings (a space now exists here) and applies it; nothing is sent, and it never runs
        /// again.
        @Test func theSpacesCatchUpBringsWhatAnOlderBuildDropped() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            // Not "kind": the fake drops a field by name on every type, and a device record has a `kind` too. So B
            // learns that the tag is a space, and the catch-up brings its order and rules.
            await t.b.transport.dropFields(["spaceOrder", "spaceRules", "spaceID", "spaceSetByHand", "discardedAt",
                                            "voiceProfileID"])
            let (space, sam) = try writeEverything(t)
            await t.settleBoth()
            await t.b.transport.dropFields([])
            #expect(folder(t.b, space)?.kind == .space && folder(t.b, space)?.spaceOrder == nil)
            #expect(folder(t.b, space)?.spaceRulesData == nil && t.b.recording(t.r1)?.spaceID == nil)
            #expect(stranger(t.b, t)?.discardedAt == nil && person(t.b, sam)?.voiceProfileID == nil)
            #expect(t.b.pending == 0)

            // A later fetch does not bring them: nothing changed on the server.
            await t.b.sync.syncNow()
            #expect(folder(t.b, space)?.spaceOrder == nil && t.b.recording(t.r1)?.spaceID == nil)

            // B updates: its account row has every catch-up but the new one.
            #expect(SyncCoordinator.catchUps.contains(SyncCoordinator.CatchUp.spacesV11))
            t.b.sync.account.catchUpsDone = (t.b.sync.account.catchUpsDone ?? [])
                .filter { $0 != SyncCoordinator.CatchUp.spacesV11 }
            try t.b.context.save()
            await t.b.relaunch()
            let sequence = await t.cloud.sequence(account: Self.account)
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == SyncCoordinator.spacesTypes.count)
            #expect(await t.b.transport.fetchFieldsCount == 1)
            expectEverything(t, space: space, sam: sam)
            #expect(Set(t.b.sync.account.catchUpsDone ?? []) == Set(SyncCoordinator.catchUps))
            #expect(t.b.pending == 0)
            #expect(await t.cloud.sequence(account: Self.account) == sequence)   // nothing sent
            expectConverged(t.devices)

            await t.b.relaunch()
            await t.b.sync.syncNow()
            #expect(await t.b.transport.refetchCount == 0)
            #expect(await t.b.transport.fetchFieldsCount == 0)
        }

        /// With no space anywhere, the catch-up refetches its three types and reads no recording.
        @Test func theSpacesCatchUpReadsNoRecordingWithoutASpace() async throws {
            let t = try await TwoDevices.make()
            defer { t.cleanup() }
            t.b.sync.account.catchUpsDone = (t.b.sync.account.catchUpsDone ?? [])
                .filter { $0 != SyncCoordinator.CatchUp.spacesV11 }
            try t.b.context.save()
            await t.b.relaunch()
            await t.b.sync.start()
            #expect(await t.b.transport.refetchCount == SyncCoordinator.spacesTypes.count)
            #expect(await t.b.transport.fetchFieldsCount == 0)
            #expect(t.b.sync.account.catchUpsDone?.contains(SyncCoordinator.CatchUp.spacesV11) == true)
            expectConverged(t.devices)
        }
    }
}
