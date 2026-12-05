import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The pure share projection (`sharing.md` "What a copy carries"): which records each person's zone should hold, at
/// which level, with which keys, and a content hash every owner device computes alike. Runs on the `library` seed:
/// Work, Personal, Ideas; A (both auto-labelled) tagged Work, B (Liam and Karan named) Work and Ideas, C (Liam named,
/// an unnamed S2) untagged.
@Suite("Sharing: projector")
@MainActor
struct ShareProjectorTests {
    typealias ID = Seeds.ID
    static let install = "install-A", salt = "salt-A"

    func seeded(device: String = "device-A") throws -> WP3Harness {
        let h = try WP3Harness(device: device)
        try h.seed(.library)
        return h
    }

    /// Every person's zone, by person id.
    func zones(_ h: WP3Harness, install: String = install, salt: String = salt) throws -> [UUID: ShareZoneProjection] {
        let zones = try #require(ShareProjector.project(try h.store.shareProjectionInput(), installID: install, salt: salt))
        return Dictionary(uniqueKeysWithValues: zones.map { ($0.personID, $0) })
    }

    func zone(_ h: WP3Harness, _ person: UUID) throws -> ShareZoneProjection {
        try #require(try zones(h)[person])
    }

    /// A ready summary made on a device whose derived id is `device`.
    static func summary(device: UUID = UUID(uuidString: "D0000000-0000-4000-8000-00000000000D")!,
                        title: String? = "Launch plan") throws -> Data {
        try RecordingSummary.ready(
            title: title, overview: "They agreed to ship on Friday.", keyPoints: ["Ship Friday"],
            actionItems: [.init(text: "Write the notes", owner: "Karan")], method: .structured,
            by: .init(device: device, channel: CaptureChannel.mac, provider: "apple", model: "apple.core3",
                      inputs: "h1:0123456789abcdef0123456789abcdef", promptVersion: 1,
                      madeAt: Date(timeIntervalSince1970: 1_764_000_000), how: .auto)
        ).encode()
    }

    // MARK: Levels

    /// Each person's zone holds a copy of each ready recording they get, at the highest of their rules on it or its
    /// tags, as `effectiveShares` says; a person with no rule still has `info` and nothing else.
    @Test func theHighestRuleWins() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let priya = try h.store.createPerson(label: "Priya", senderName: "Liam W")
        let nobody = try h.store.createPerson(label: "Nobody", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .summary)
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .transcript)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .audio)
        try h.store.setShare(personID: priya, target: .tag(ID.tagIdeas), level: .summary)
        try h.store.setShare(personID: priya, target: .recording(ID.recordingC), level: .transcript)

        let zones = try zones(h)
        #expect(zones.count == 3)
        let s = try #require(zones[sam]), p = try #require(zones[priya]), n = try #require(zones[nobody])
        #expect(s.levels == [ID.recordingA: .summary, ID.recordingB: .audio])
        #expect(s.audioRecordingIDs == [ID.recordingB])
        #expect(p.levels == [ID.recordingB: .summary, ID.recordingC: .transcript])
        #expect(p.audioRecordingIDs.isEmpty)
        #expect(n.levels.isEmpty && n.recordings.isEmpty)
        #expect(n.recordNames == [.info])
        #expect(s.zoneName == "Share-\(sam.uuidString)")
        #expect(s.recordNames == [.info, .recording(ID.recordingA), .recording(ID.recordingB)].sorted(by: ShareRecordName.writeOrder))
        #expect(s.recordings[ID.recordingB]?.fields[ShareKey.level] == .string("audio"))
        #expect(s.recordings[ID.recordingA]?.fields[ShareKey.level] == .string("summary"))
        #expect(s.info.fields[ShareKey.senderName] == .string("Liam"))
        #expect(p.info.fields[ShareKey.senderName] == .string("Liam W"))

        // The projection's levels and the store's agree for every recording and person.
        let levels = ShareProjector.levels(try h.store.shareProjectionInput())
        for recording in [ID.recordingA, ID.recordingB, ID.recordingC] {
            var fromProjector: [UUID: ShareLevel] = [:]
            for (person, theirs) in levels { if let level = theirs[recording] { fromProjector[person] = level } }
            #expect(fromProjector == (try h.store.effectiveShares(recordingID: recording)))
        }
    }

    /// Untagging a recording drops its copy from a tag's share; a recording that is not ready has no copy, even when
    /// shared by id; a recording no rule reaches is never read.
    @Test func untaggingOrARecordingNotReadyDropsTheCopy() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: .transcript)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingC), level: .summary)
        #expect(Set(try zone(h, sam).recordings.keys) == [ID.recordingA, ID.recordingB, ID.recordingC])

        try h.store.removeTag(ID.tagWork, fromRecording: ID.recordingA)
        #expect(Set(try zone(h, sam).recordings.keys) == [ID.recordingB, ID.recordingC])

        try h.recording(ID.recordingC).stage = .transcribing
        try h.context.save()
        #expect(Set(try zone(h, sam).recordings.keys) == [ID.recordingB])
        #expect(try h.store.shareProjectionInput().recordings.keys.sorted { $0.uuidString < $1.uuidString } == [ID.recordingB])

        try h.store.setShare(personID: sam, target: .tag(ID.tagWork), level: nil)
        try h.store.setShare(personID: sam, target: .recording(ID.recordingC), level: nil)
        #expect(try zone(h, sam).recordNames == [.info])
        #expect(try h.store.shareProjectionInput().recordings.isEmpty)
    }

    /// Tag rules read recordings lightly (ids and tags) before the reached ones are fetched whole: a recording a
    /// pre-V6 build wrote (no `tagIDs`, only its folder) is still reached through its folder, with its full content,
    /// and only reached recordings are snapshotted.
    @Test func aLegacyFolderStillReachesATagShare() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        let ideas = ID.tagIdeas
        let tag = try #require(try h.context.fetch(FetchDescriptor<Folder>(predicate: #Predicate { $0.id == ideas })).first)
        let c = try h.recording(ID.recordingC)
        c.tagIDs = nil
        c.folder = tag
        try h.context.save()
        try h.store.setShare(personID: sam, target: .tag(ID.tagIdeas), level: .transcript)

        let input = try h.store.shareProjectionInput()
        #expect(Set(input.recordings.keys) == [ID.recordingB, ID.recordingC])
        let snapshot = try #require(input.recordings[ID.recordingC])
        #expect(snapshot.tagIDs == [ID.tagIdeas])
        #expect(snapshot.transcriptData == c.transcriptData && snapshot.transcriptData != nil)
        #expect(Set(try zone(h, sam).recordings.keys) == [ID.recordingB, ID.recordingC])
    }

    // MARK: What a copy carries

    /// At the summary level a copy has no transcript and no speakers (null keys, so a level drop clears them on the
    /// server); from the transcript level it has the stored transcript bytes and the speakers.
    @Test func summaryLevelHasNoTranscriptOrSpeakers() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .summary)
        let b = try h.recording(ID.recordingB)
        let summaryCopy = try #require(try zone(h, sam).recordings[ID.recordingB])
        #expect(summaryCopy.fields[ShareKey.transcript] == .null)
        #expect(summaryCopy.fields[ShareKey.speakers] == .null)
        #expect(summaryCopy.fields[ShareKey.createdAt] == .int(SyncMillis.millis(b.createdAt)))
        #expect(summaryCopy.fields[ShareKey.duration] == .double(b.duration))

        for level in [ShareLevel.transcript, .audio] {
            try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: level)
            let copy = try #require(try zone(h, sam).recordings[ID.recordingB])
            #expect(copy.fields[ShareKey.transcript] == .asset(try #require(b.transcriptData)))
            let json = try #require(copy.fields[ShareKey.speakers]?.string)
            #expect(ShareCopyContent.decodeSpeakers(json) == [
                SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 0, name: "Liam", auto: false),
                SharedSpeaker(key: "S2", ordinal: 2, colourSlot: 1, name: "Karan", auto: false),
            ])
            #expect(copy.contentHash != summaryCopy.contentHash)
        }
        // The level is part of the hash: audio and transcript copies of the same content differ.
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .transcript)
        let transcriptHash = try #require(try zone(h, sam).recordings[ID.recordingB]).contentHash
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .audio)
        #expect(try #require(try zone(h, sam).recordings[ID.recordingB]).contentHash != transcriptHash)
    }

    /// A named or auto-labelled speaker carries the saved voice's name (auto marked), and after Forget the name kept;
    /// an unnamed or suggested speaker carries no name at all (never "Speaker N", never the suggestion).
    @Test func aSuggestedSpeakerIsNil() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let a = try h.recording(ID.recordingA), c = try h.recording(ID.recordingC)
        #expect(ShareCopyContent.speakers(of: a) == [
            SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 0, name: "Liam", auto: true),
            SharedSpeaker(key: "S2", ordinal: 2, colourSlot: 1, name: "Karan", auto: true),
        ])
        #expect(ShareCopyContent.speakers(of: c)[1] == SharedSpeaker(key: "S2", ordinal: 2, colourSlot: 1, name: nil,
                                                                      auto: false))
        let karan = try #require(try h.profile(named: "Karan"))
        let s2 = try #require(c.speaker("S2"))
        s2.label = .suggested
        s2.suggestedProfileID = karan.id
        try h.context.save()
        #expect(ShareCopyContent.speakers(of: c)[1].name == nil)
        let json = ShareCopyContent.encodeSpeakers(ShareCopyContent.speakers(of: c))
        #expect(!json.contains("Speaker") && !json.contains("Karan"))
        #expect(!json.contains("\"name\":null"))

        // Forget keeps the name on every speaker as a snapshot: it is still sent.
        try h.store.forgetProfile(karan.id)
        #expect(ShareCopyContent.speakers(of: a)[1].name == "Karan")
    }

    /// The owner's summary goes without `by.device` (the derived device id is not for other people); everything else
    /// is kept, and the recipient reads it back in full.
    @Test func byDeviceIsStripped() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let device = UUID(uuidString: "D0000000-0000-4000-8000-00000000000D")!
        let stored = try Self.summary(device: device)
        try h.recording(ID.recordingB).storeSummaryData(stored)
        try h.context.save()
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .summary)
        let copy = try #require(try zone(h, sam).recordings[ID.recordingB])
        guard case .bytes(let sent)? = copy.fields[ShareKey.summary] else {
            Issue.record("no summary bytes")
            return
        }
        #expect(!String(decoding: sent, as: UTF8.self).contains(device.uuidString))
        let object = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        let by = try #require(object["by"] as? [String: Any])
        #expect(by["device"] == nil)
        #expect(by["model"] as? String == "apple.core3" && by["inputs"] as? String == "h1:0123456789abcdef0123456789abcdef")
        #expect(object["overview"] as? String == "They agreed to ship on Friday.")

        // Read back: the same summary with a zero device.
        guard case .ready(let read) = ShareCopyContent.readSentSummary(sent) else {
            Issue.record("the sent summary does not read as ready")
            return
        }
        var expected = try #require(RecordingSummary.read(stored).summary)
        expected.by.device = ShareCopyContent.unknownDevice
        #expect(read == expected)

        // Any format version goes: a newer summary is stripped too and reads as newer; bytes that are not a JSON
        // object are not sent.
        let newer = Data(#"{"v":9,"by":{"device":"\#(device.uuidString)","model":"x"},"future":[1,2]}"#.utf8)
        let sentNewer = try #require(ShareCopyContent.sentSummary(newer))
        #expect(!String(decoding: sentNewer, as: UTF8.self).contains(device.uuidString))
        #expect(String(decoding: sentNewer, as: UTF8.self).contains("future"))
        #expect(ShareCopyContent.readSentSummary(sentNewer) == .newer)
        #expect(ShareCopyContent.sentSummary(Data("not json".utf8)) == nil)
        #expect(ShareCopyContent.sentSummary(Data("[1]".utf8)) == nil)
        #expect(ShareCopyContent.sentSummary(nil) == nil)
        #expect(ShareCopyContent.readSentSummary(nil) == .none)
    }

    /// Every write sets every key of its type, with null for what the level or content leaves out, plus `sv`, `pv`,
    /// `contentHash` and `writer`: for `info`, `xr.` (the least-filled copy: no title, language, summary, transcript
    /// or speakers) and `xa.`.
    @Test(arguments: ShareRecordType.allCases)
    func everyKeyIsSetEvenWhenNil(type: ShareRecordType) throws {
        let id = UUID()
        let record: ShareCopyRecord
        switch type {
        case .info:
            record = ShareProjector.infoRecord(SharePersonSnapshot(id: id, senderName: "Liam"), writer: "w")
        case .recording:
            let bare = ShareRecordingSnapshot(id: id, isReady: true, createdAt: Seeds.Dates.a, duration: 12, typedTitle: nil,
                                              summaryData: nil, language: nil, tagIDs: [], transcriptData: nil,
                                              speakers: [])
            record = ShareProjector.recordingRecord(bare, level: .summary, writer: "w")
            for key in [ShareKey.title, ShareKey.language, ShareKey.summary, ShareKey.transcript, ShareKey.speakers] {
                #expect(record.fields[key] == .null, "\(key)")
            }
            // At the transcript level with no transcript yet, the transcript is still a null key.
            let transcriptLevel = ShareProjector.recordingRecord(bare, level: .transcript, writer: "w")
            #expect(Set(transcriptLevel.fields.keys) == Set(type.allKeys))
            #expect(transcriptLevel.fields[ShareKey.transcript] == .null)
        case .audio:
            let descriptor = AudioDescriptor(recordingID: id, format: .aac16kMono, bytes: 14_000_000,
                                             sha256: String(repeating: "a", count: 64), duration: 12)
            let url = URL(string: "https://www.icloud.com/share/0fakeaudio-1")!
            record = ShareProjector.audioPointer(recordingID: id, url: url, descriptor: descriptor, writer: "w")
            #expect(record.fields[ShareKey.audio] == .null, "a pointer holds no asset")
            #expect(record.fields[ShareKey.url] == .string(url.absoluteString))
        }
        #expect(record.type == type)
        #expect(Set(record.fields.keys) == Set(type.allKeys))
        #expect(Set(type.allKeys).isSuperset(of: ShareKey.common))
        #expect(record.fields[ShareKey.sv] == .int(1) && record.fields[ShareKey.pv] == .int(1) && record.pv == 1)
        #expect(record.writer == "w")
        #expect(record.contentHash.count == 64)
        // The CloudKit delta's field counts (`build-plan.md` "Sharing"), without `sv`; `SharedAudio` gained `url` (the
        // record-level audio share's link) on 2026-12-05.
        let expectedCount: [ShareRecordType: Int] = [.info: 4, .recording: 11, .audio: 9]
        #expect(type.allKeys.filter { $0 != ShareKey.sv }.count == expectedCount[type])
    }

    // MARK: Equal on every device

    /// Two owner devices with the same synced data compute the same records (equal hashes) whatever their install,
    /// store order or locale: no title is never a date, speakers never "Speaker N", numbers and doubles are written
    /// locale-free. Only `writer` differs.
    @Test func theHashIsEqualAcrossDevicesAndLocales() throws {
        let a = try seeded(device: "device-A"), b = try seeded(device: "device-B")
        defer { a.cleanup(); b.cleanup() }
        let summary = try Self.summary()
        // The same person and rule ids on both, as sync gives every device.
        let person = UUID(uuidString: "5A000000-0000-4000-8000-000000000001")!
        let rule = UUID(uuidString: "5A000000-0000-4000-8000-000000000002")!
        for (i, h) in [a, b].enumerated() {
            try h.recording(ID.recordingB).storeSummaryData(summary)
            // Sync carries a transcript's bytes as they are; two seeds encode the same document with keys in another
            // order, so B takes A's bytes, as it would from iCloud.
            for id in [ID.recordingA, ID.recordingB] where i == 1 {
                try h.recording(id).transcriptData = try a.recording(id).transcriptData
            }
            h.context.insert(SharePerson(id: person, label: "Sam", senderName: "Liam", createdAt: Seeds.Dates.d))
            h.context.insert(ShareRule(id: rule, personID: person, targetKindRaw: "tag", targetID: ID.tagWork,
                                       tagNameKey: nil, levelRaw: "transcript", createdAt: Seeds.Dates.d))
            try h.context.save()
        }
        let za = try #require(try zones(a, install: "install-A", salt: "salt-A")[person])
        let zb = try #require(try zones(b, install: "install-B", salt: "salt-B")[person])
        #expect(za.recordings.count == 2)
        #expect(za.recordNames == zb.recordNames)
        #expect(za.info.contentHash == zb.info.contentHash)
        for (id, record) in za.recordings {
            let other = try #require(zb.recordings[id])
            #expect(record.contentHash == other.contentHash)
            var fa = record.fields, fb = other.fields
            fa[ShareKey.writer] = nil
            fb[ShareKey.writer] = nil
            #expect(fa == fb)
            #expect(record.writer != other.writer)
        }
        // A has no typed title and no summary: its title is null, never the localised card date.
        let copyA = try #require(za.recordings[ID.recordingA])
        #expect(copyA.fields[ShareKey.title] == .null)
        // Pinned, so a change to the canonical form (and so to every owner's hashes) is seen: `info` with sender
        // "Liam", sv 1, pv 1, i.e. sha256 of `{"pv":{"i":1},"senderName":{"s":"Liam"},"sv":{"i":1}}` (worked out with
        // `shasum -a 256` outside Swift).
        #expect(za.info.contentHash == ShareCopyRecord.hash([ShareKey.senderName: .string("Liam"), ShareKey.sv: .int(1),
                                                             ShareKey.pv: .int(1)]))
        #expect(za.info.contentHash == "0c652c585d02a8529094acc0709e3d7b0bd7f6639e57d3d96c43257295521a86")
    }

    /// Two speakers on one key (two devices separated the recording again at once): the one with the smallest id names
    /// the key in the copy, as on the owner's own transcript and summary inputs, whatever order the store holds them
    /// in, so the copy's hash and the recipient's summary inputs never depend on store order (M11 rule, lead note).
    @Test(arguments: [false, true], [false, true])
    func speakersSharingAKeyAreNamedByTheSmallestID(duplicateIsSmaller: Bool, duplicateFirst: Bool) throws {
        let h = try seeded()
        defer { h.cleanup() }
        let b = try h.recording(ID.recordingB)
        let original = try #require(b.speaker("S1"))
        let id = duplicateIsSmaller ? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
                                    : UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let bo = VoiceProfile(name: "Bo", colourSlot: 2, embeddingModelKey: "test", now: Seeds.Dates.d)
        h.context.insert(bo)
        let duplicate = RecordingSpeaker(id: id, key: "S1", ordinal: original.ordinal, colourSlot: 5)
        duplicate.profile = bo
        duplicate.label = .named
        h.context.insert(duplicate)
        b.speakers = duplicateFirst ? [duplicate] + b.speakers : b.speakers + [duplicate]
        try h.context.save()
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .transcript)

        let copy = try #require(try zone(h, sam).recordings[ID.recordingB])
        let speakers = try #require(ShareCopyContent.decodeSpeakers(copy.fields[ShareKey.speakers]?.string))
        #expect(speakers.count == 2)
        let s1 = try #require(speakers.first { $0.key == "S1" })
        #expect(s1.name == (duplicateIsSmaller ? "Bo" : "Liam"))
        #expect(s1.colourSlot == (duplicateIsSmaller ? 5 : original.colourSlot))
        #expect(s1.name == SummaryInputs.source(b).names["S1"])

        // The other order gives the same record.
        b.speakers = Array(b.speakers.reversed())
        try h.context.save()
        #expect(try zone(h, sam).recordings[ID.recordingB] == copy)
    }

    /// What a recipient builds the summary inputs from (the copy's transcript, speakers and language) gives the
    /// owner's own inputs, lines and hash alike: named, auto-labelled, unnamed and suggested speakers, a turn moved to
    /// another speaker, and a pinned language.
    @Test func aCopysSummaryInputsMatchTheOwners() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let c = try h.recording(ID.recordingC)
        c.languageRaw = "en"
        let s2 = try #require(c.speaker("S2"))
        s2.label = .suggested
        s2.suggestedProfileID = try #require(try h.profile(named: "Karan")).id
        try h.context.save()
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        for id in [ID.recordingA, ID.recordingB, ID.recordingC] {
            try h.store.setShare(personID: sam, target: .recording(id), level: .transcript)
        }
        let z = try zone(h, sam)
        for id in [ID.recordingA, ID.recordingB, ID.recordingC] {
            let copy = try #require(z.recordings[id])
            guard case .asset(let transcript)? = copy.fields[ShareKey.transcript] else {
                Issue.record("no transcript for \(id)")
                continue
            }
            let input = ShareCopyContent.summaryInput(
                transcriptData: transcript, language: copy.fields[ShareKey.language]?.string,
                speakers: try #require(ShareCopyContent.decodeSpeakers(copy.fields[ShareKey.speakers]?.string)))
            let owners = SummaryInputs.make(try h.recording(id))
            #expect(input == owners)
            #expect(input.hash == owners.hash)
            #expect(!input.isEmpty)
        }
        #expect(SummaryInputs.make(c).lines.contains { $0.speaker == "Speaker 2" })
    }

    /// The title is the typed title, else the summary's automatic title, else nothing.
    @Test func theTitleIsTypedElseAutomaticElseNone() throws {
        let h = try seeded()
        defer { h.cleanup() }
        let sam = try h.store.createPerson(label: "Sam", senderName: "Liam")
        try h.store.setShare(personID: sam, target: .recording(ID.recordingB), level: .summary)
        func title() throws -> ShareValue? { try zone(h, sam).recordings[ID.recordingB]?.fields[ShareKey.title] }
        #expect(try title() == .null)
        try h.recording(ID.recordingB).storeSummaryData(try Self.summary(title: "Launch plan"))
        try h.context.save()
        #expect(try title() == .string("Launch plan"))
        try h.store.rename(id: ID.recordingB, title: "Weekly sync")
        #expect(try title() == .string("Weekly sync"))
    }

    // MARK: Names and writers

    /// `writer` is per install and zone, so two zones of one device cannot be linked; equal inputs give the same
    /// writer; an empty install id writes nothing (no projection).
    @Test func theWriterIsPerInstallAndZone() throws {
        let one = ShareZoneName.zoneName(personID: UUID()), two = ShareZoneName.zoneName(personID: UUID())
        let w = try #require(ShareProjector.writer(installID: "i", salt: "s", zoneName: one))
        #expect(w.count == 16 && w.allSatisfy(\.isHexDigit))
        #expect(ShareProjector.writer(installID: "i", salt: "s", zoneName: one) == w)
        #expect(ShareProjector.writer(installID: "i", salt: "s", zoneName: two) != w)
        #expect(ShareProjector.writer(installID: "j", salt: "s", zoneName: one) != w)
        #expect(ShareProjector.writer(installID: "i", salt: "t", zoneName: one) != w)
        #expect(ShareProjector.writer(installID: "", salt: "s", zoneName: one) == nil)

        let h = try seeded()
        defer { h.cleanup() }
        _ = try h.store.createPerson(label: "Sam", senderName: "Liam")
        #expect(ShareProjector.project(try h.store.shareProjectionInput(), installID: "", salt: "s") == nil)
        let zone = try #require(ShareProjector.project(try h.store.shareProjectionInput(), installID: "i", salt: "s")?.first)
        #expect(zone.info.writer == ShareProjector.writer(installID: "i", salt: "s", zoneName: zone.zoneName))
    }

    /// Zone and record names parse only as written, so one person or record never has two names, and
    /// `cloudkit.zoneshare` and unknown names are never ours.
    @Test func zoneAndRecordNamesParseStrictly() {
        let id = UUID()
        #expect(ShareZoneName.personID(zoneName: "Share-\(id.uuidString)") == id)
        for bad in ["Share-\(id.uuidString.lowercased())", "Library", "_defaultZone", "Share-", "share-\(id.uuidString)",
                    "Share-\(id.uuidString)x"] {
            #expect(ShareZoneName.personID(zoneName: bad) == nil, "\(bad)")
        }
        for name in [ShareRecordName.info, .recording(id), .audio(id)] {
            #expect(ShareRecordName(name.name) == name)
        }
        #expect(ShareRecordName.recording(id).name == "xr.\(id.uuidString)")
        #expect(ShareRecordName.audio(id).name == "xa.\(id.uuidString)")
        for bad in ["cloudkit.zoneshare", "xr.\(id.uuidString.lowercased())", "xr.", "xb.\(id.uuidString)", "Info",
                    "rec.\(id.uuidString)"] {
            #expect(ShareRecordName(bad) == nil, "\(bad)")
        }
        // Write order: info, then each recording's copy before its audio.
        let a = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let b = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        let shuffled: [ShareRecordName] = [.audio(b), .recording(b), .audio(a), .info, .recording(a)]
        let ordered: [ShareRecordName] = [.info, .recording(a), .audio(a), .recording(b), .audio(b)]
        #expect(shuffled.sorted(by: ShareRecordName.writeOrder) == ordered)
    }

    /// The projector version is part of the hash, so a newer projector's records never hash equal to an older one's.
    @Test func theProjectorVersionIsPartOfTheHash() {
        let content: [String: ShareValue] = [ShareKey.senderName: .string("Liam")]
        let one = ShareCopyRecord.make(.info, content: content, writer: "w")
        let two = ShareCopyRecord.make(.info, content: content, writer: "w", projectorVersion: 2)
        #expect(one.contentHash != two.contentHash && two.pv == 2)
        // The writer and an audio file are never part of it; a pointer's link is.
        #expect(ShareCopyRecord.make(.info, content: content, writer: "other").contentHash == one.contentHash)
        let id = UUID()
        func audio(_ path: String) -> ShareCopyRecord {
            ShareCopyRecord.make(.audio(id), content: [ShareKey.audio: .file(URL(fileURLWithPath: path)),
                                                       ShareKey.bytes: .int(10)], writer: "w")
        }
        #expect(audio("/a.m4a").contentHash == audio("/b/c.m4a").contentHash)
        let descriptor = AudioDescriptor(recordingID: id, format: .aac16kMono, bytes: 10, sha256: "s", duration: 1)
        func pointer(_ link: String) -> ShareCopyRecord {
            ShareProjector.audioPointer(recordingID: id, url: URL(string: link)!, descriptor: descriptor, writer: "w")
        }
        #expect(pointer("https://www.icloud.com/share/0a").contentHash != pointer("https://www.icloud.com/share/0b").contentHash)
    }
}
