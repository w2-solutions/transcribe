import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Filing in the store (`LibraryStore+Filing.swift`): what `fileIntoSpace` reads and writes, and the reason line.
@Suite("SpaceFiling store")
@MainActor
struct SpaceFilingStoreTests {
    @discardableResult
    func space(_ h: WP3Harness, _ name: String, order: Int, devices: [String] = []) throws -> UUID {
        let f = Folder(name: name, createdAt: Seeds.Dates.d)
        f.kind = .space
        f.spaceOrder = order
        f.spaceRules = SpaceRules(filingDeviceIDs: devices)
        h.context.insert(f)
        try h.context.save()
        return f.id
    }

    func person(_ h: WP3Harness, _ name: String, in spaces: [UUID], isMe: Bool = false) throws -> VoiceProfile {
        let p = VoiceProfile(name: name, colourSlot: 0, embeddingModelKey: EmbeddingModelID.fake.key, now: Seeds.Dates.d)
        p.tagIDs = spaces.sorted { $0.uuidString < $1.uuidString }
        p.isMe = isMe
        h.context.insert(p)
        try h.context.save()
        return p
    }

    /// A ready two-speaker recording (S1 spoke 30 s, S2 20 s), nobody named. `own`: its WAV is on this device, as for a
    /// recording made here.
    func recording(_ h: WP3Harness, own: Bool = true) throws -> UUID {
        let id = try h.readyRecording(turns: SeedContent.conversationB,
                                      drafts: [WP3Docs.draft("S1", 1, clean: 12, total: 30, vector: nil),
                                               WP3Docs.draft("S2", 2, clean: 8, total: 20, vector: nil)])
        if own { try writeAudio(h, id) }
        return id
    }

    func writeAudio(_ h: WP3Harness, _ id: UUID) throws {
        try Data("RIFF".utf8).write(to: h.paths.audioURL(fileName: try h.recording(id).audioFileName))
    }

    func label(_ h: WP3Harness, _ id: UUID, _ key: String, as p: VoiceProfile?,
               _ label: SpeakerLabelState = .named) throws -> RecordingSpeaker {
        let s = try #require(try h.recording(id).speakers.first { $0.key == key })
        s.profile = p
        s.label = label
        try h.context.save()
        return s
    }

    func line(_ h: WP3Harness, _ id: UUID) throws -> String { try h.store.spaceExplanation(recordingID: id).line }

    // MARK: When a recording becomes ready

    @Test func readyFilesIntoTheTopPersonsSpace() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let work = try space(h, "Work", order: 0)
        let reno = try space(h, "Renovation", order: 1)
        let karan = try person(h, "Karan", in: [work])
        let sam = try person(h, "Sam", in: [reno])
        let id = try recording(h)
        _ = try label(h, id, "S1", as: karan, .autoLabelled)
        _ = try label(h, id, "S2", as: sam)

        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .ready)
                == .file(spaceID: work, reason: .person(profileID: karan.id)))
        let r = try h.recording(id)
        #expect(r.spaceID == work)
        #expect(r.spaceSetByHand == false)
        #expect(!h.context.hasChanges)
        #expect(try line(h, id) == "Filed in Work, because Karan is a Work person.")
    }

    @Test func readyWithNobodyMarksTheRecordingAsFiledHere() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        try space(h, "Work", order: 0)
        let id = try recording(h)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .ready) == .unchanged)
        let r = try h.recording(id)
        #expect(r.spaceID == nil)
        #expect(r.spaceSetByHand == false)
        #expect(try line(h, id) == "Not in a space. Choose one to file it.")
    }

    @Test func withNoSpaceAtAllNothingIsWritten() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let karan = try person(h, "Karan", in: [])
        let id = try recording(h)
        _ = try label(h, id, "S1", as: karan)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .ready) == .unchanged)
        let r = try h.recording(id)
        #expect(r.spaceID == nil && r.spaceSetByHand == nil)
        #expect(!h.context.hasChanges)
    }

    @Test func theDeviceRuleUsesThisDevicesID() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let device = try #require(h.store.deviceRecordID)
        try space(h, "Personal", order: 0)
        let work = try space(h, "Work", order: 1, devices: [device.uuidString])
        let id = try recording(h)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .ready)
                == .file(spaceID: work, reason: .device(deviceID: device.uuidString)))
        #expect(try h.recording(id).spaceID == work)
        #expect(try line(h, id) == "Filed in Work, because it was recorded on this iPhone.")

        // With a device report naming this device, the line uses its name.
        let row = LibraryDevice(id: device, kind: CaptureChannel.iphone, appVersion: "1.0", summarizerRaw: "", now: Seeds.Dates.d)
        row.modelsData = ModelRowCodec.encode(DeviceReport(auto: false, name: "Liam’s iPhone", rows: []))
        h.context.insert(row)
        try h.context.save()
        #expect(try line(h, id) == "Filed in Work, because it was recorded on Liam’s iPhone.")
    }

    @Test func youAndDiscardedVoicesNeverCount() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let work = try space(h, "Work", order: 0)
        let personal = try space(h, "Personal", order: 1)
        let liam = try person(h, "Liam", in: [personal], isMe: true)
        let karan = try person(h, "Karan", in: [work])
        let id = try recording(h)
        _ = try label(h, id, "S1", as: liam)   // You spoke most
        _ = try label(h, id, "S2", as: karan)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .ready)
                == .file(spaceID: work, reason: .person(profileID: karan.id)))

        // A discard only holds on a voice without a name (`isDiscarded`): a discard beside a name, which only sync
        // can leave (two devices, one discarding while the other named), is not in force, so the named person still
        // files the recording. Discarded unnamed voices never count because filing reads named voices only
        // (`SpaceFilingTests` covers `isDiscarded` in the pure decision).
        let other = try recording(h)
        let sam = try person(h, "Sam", in: [personal])
        try label(h, other, "S1", as: sam).markDiscarded(at: Seeds.Dates.d)
        _ = try label(h, other, "S2", as: karan)
        try h.context.save()
        #expect(try h.store.fileIntoSpace(recordingID: other, trigger: .ready)
                == .file(spaceID: personal, reason: .person(profileID: sam.id)))
    }

    // MARK: Set by hand

    @Test func aSpaceSetByHandIsNeverChanged() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let work = try space(h, "Work", order: 0)
        let personal = try space(h, "Personal", order: 1)
        let karan = try person(h, "Karan", in: [work])
        let id = try recording(h)
        _ = try label(h, id, "S1", as: karan)
        try h.recording(id).setSpace(personal, byHand: true)
        try h.context.save()
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .ready) == .unchanged)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .naming) == .unchanged)
        let r = try h.recording(id)
        #expect(r.spaceID == personal && r.spaceSetByHand == true)
        #expect(try line(h, id) == "You put this in Personal.")
    }

    // MARK: After a naming

    @Test func aNamingNeverFilesARecordingFromBeforeSpaces() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        // Ready before any space existed, so the ready filing wrote nothing: its space fields are nil.
        let id = try recording(h)
        let work = try space(h, "Work", order: 0)
        let karan = try person(h, "Karan", in: [work])
        _ = try label(h, id, "S1", as: karan)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .naming) == .unchanged)
        #expect(try h.recording(id).spaceID == nil)
        #expect(try h.recording(id).spaceSetByHand == nil)
    }

    @Test func aNamingNeverFilesARecordingMadeOnAnotherDevice() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let work = try space(h, "Work", order: 0)
        let karan = try person(h, "Karan", in: [work])
        let id = try recording(h, own: false)   // as one that arrived by sync: no WAV here
        try h.recording(id).setSpace(nil, byHand: false)
        _ = try label(h, id, "S1", as: karan)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .naming) == .unchanged)
        #expect(try h.recording(id).spaceID == nil)
        // Its person line still shows once it is in Work (filed on the device that made it).
        try h.recording(id).setSpace(work, byHand: false)
        try h.context.save()
        #expect(try line(h, id) == "Filed in Work, because Karan is a Work person.")

        // Another channel's recording is not this device's either, even with a WAV.
        let other = try recording(h)
        try h.recording(other).captureChannel = CaptureChannel.mac
        try h.recording(other).setSpace(nil, byHand: false)
        _ = try label(h, other, "S1", as: karan)
        #expect(try h.store.fileIntoSpace(recordingID: other, trigger: .naming) == .unchanged)
    }

    @Test func aNamingMovesTheRecordingButNeverToNoSpace() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let work = try space(h, "Work", order: 0)
        let reno = try space(h, "Renovation", order: 1)
        let karan = try person(h, "Karan", in: [work])
        let sam = try person(h, "Sam", in: [reno])
        let id = try recording(h)
        _ = try label(h, id, "S2", as: karan, .autoLabelled)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .ready)
                == .file(spaceID: work, reason: .person(profileID: karan.id)))

        // Karan turns out to be someone else: nobody recognised is left, and the recording stays in Work.
        _ = try label(h, id, "S2", as: nil, .unnamed)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .naming) == .unchanged)
        #expect(try h.recording(id).spaceID == work)
        #expect(try line(h, id) == "In Work.")

        // Naming the longer speaker Sam moves it to Renovation.
        _ = try label(h, id, "S1", as: sam)
        #expect(try h.store.fileIntoSpace(recordingID: id, trigger: .naming)
                == .file(spaceID: reno, reason: .person(profileID: sam.id)))
        let r = try h.recording(id)
        #expect(r.spaceID == reno && r.spaceSetByHand == false)
        #expect(try line(h, id) == "Filed in Renovation, because Sam is a Renovation person.")
    }

    @Test func applyFilingWritesWithoutSaving() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let work = try space(h, "Work", order: 0)
        let karan = try person(h, "Karan", in: [work])
        let id = try recording(h)
        _ = try label(h, id, "S1", as: karan)
        let r = try h.recording(id)
        let result = h.store.applyFiling(to: r, trigger: .ready)
        #expect(result.changed)
        #expect(result.decision == .file(spaceID: work, reason: .person(profileID: karan.id)))
        #expect(h.context.hasChanges)
        // A second run changes nothing.
        try h.context.save()
        #expect(!h.store.applyFiling(to: r, trigger: .ready).changed)
    }
}
