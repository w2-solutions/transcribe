import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The recipient's lists (`sharing-ui.md` "Kit types"): one item per (owner, recording) at the highest level, sections
/// by sender name, items newest first, the preview's fallbacks, and the entry row's summary.
@Suite("Sharing UI: shared list")
struct SharedListModelTests {
    static let r1 = UUID(), r2 = UUID(), r3 = UUID()
    static func date(_ day: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400) }

    func copy(_ owner: String, _ zone: String, _ id: UUID, _ level: ShareLevel?, day: Int, overview: String? = nil,
              start: String? = nil, unseen: Bool = false) -> SharedListModel.Copy {
        SharedListModel.Copy(key: "\(owner)|\(zone)|\(id)", ownerKey: owner, zoneName: zone, recordingID: id, level: level,
                             title: nil, createdAt: Self.date(day), duration: 60, overview: overview,
                             transcriptStart: start, newerFormat: false, isUnseen: unseen)
    }

    @Test func oneItemPerOwnerRecordingAtTheHighestLevel() {
        let senders = [SharedSenderItem(ownerKey: "sam", zoneName: "Share-1", name: "Sam"),
                       SharedSenderItem(ownerKey: "sam", zoneName: "Share-2", name: nil)]
        let copies = [copy("sam", "Share-1", Self.r1, .summary, day: 1, unseen: true),
                      copy("sam", "Share-2", Self.r1, .audio, day: 1, start: "Hello there"),
                      copy("sam", "Share-1", Self.r2, nil, day: 3)]
        let sections = SharedListModel.items(copies, senders: senders)
        #expect(sections.count == 1)
        let sam = sections[0]
        #expect(sam.name == "Sam" && sam.zoneNames == ["Share-1", "Share-2"])
        #expect(sam.items.map(\.recordingID) == [Self.r2, Self.r1], "newest first")
        let item = sam.items[1]
        #expect(item.level == .audio && item.zoneName == "Share-2", "the highest level wins")
        #expect(item.isUnseen, "unseen when either copy is")
        #expect(item.preview == "Hello there")
        #expect(!item.previewIsOverview, "a transcript's start is no overview")
        #expect(sam.items[0].level == nil, "a level this build does not know still lists")
    }

    @Test func sectionsBySenderNameAndCopiesWithoutASenderAreLeftOut() {
        let senders = [SharedSenderItem(ownerKey: "z", zoneName: "Share-z", name: "Priya"),
                       SharedSenderItem(ownerKey: "a", zoneName: "Share-a", name: "Sam"),
                       SharedSenderItem(ownerKey: "n", zoneName: "Share-n", name: nil)]
        let copies = [copy("a", "Share-a", Self.r1, .transcript, day: 1),
                      copy("gone", "Share-g", Self.r2, .transcript, day: 2)]
        let sections = SharedListModel.items(copies, senders: senders)
        #expect(sections.map(\.name) == ["Priya", "Sam", "Someone"])
        #expect(sections.flatMap(\.items).map(\.recordingID) == [Self.r1])
        #expect(sections[0].items.isEmpty, "Nothing shared by Priya yet")
        #expect(SharedListModel.entrySummary(senders) == "From Priya, Sam and 1 other")
        #expect(SharedListModel.entrySummary(Array(senders.prefix(2))) == "From Priya and Sam")
        #expect(SharedListModel.entrySummary([senders[1], SharedSenderItem(ownerKey: "a", zoneName: "Share-b", name: nil)])
                == "From Sam", "one name per owner")
    }

    @Test func previewIsTheOverviewElseTheTranscriptStartElseSummaryOnly() {
        #expect(SharedListModel.preview(copy("a", "z", Self.r1, .transcript, day: 1, overview: " Planned it. ", start: "Hi"),
                                        senderName: "Sam") == "Planned it.")
        #expect(SharedListModel.preview(copy("a", "z", Self.r1, .transcript, day: 1, start: "Hi"), senderName: "Sam") == "Hi")
        let long = String(repeating: "word ", count: 60)
        let cut = SharedListModel.preview(copy("a", "z", Self.r1, .transcript, day: 1, start: long), senderName: "Sam")
        #expect(cut.count == SharedListModel.previewLength && cut.hasSuffix("…"))
        #expect(SharedListModel.preview(copy("a", "z", Self.r1, .summary, day: 1), senderName: "Sam")
                == "Sam shared the summary only.")
        #expect(SharedListModel.preview(copy("a", "z", Self.r1, nil, day: 1), senderName: "Sam")
                == "Sam shared the summary only.", "an unknown level reads as summary only")
        // A transcript or audio copy with no text yet (no speech, nothing decoded) never claims to be summary only.
        #expect(SharedListModel.preview(copy("a", "z", Self.r1, .transcript, day: 1), senderName: "Sam") == "")
        #expect(SharedListModel.preview(copy("a", "z", Self.r1, .audio, day: 1, start: "  "), senderName: "Sam") == "")
    }

    /// A home row reads a copy's preview as "Summary: …" only when it is the sender's overview.
    @Test func anItemSaysWhenItsPreviewIsTheOverview() {
        let senders = [SharedSenderItem(ownerKey: "sam", zoneName: "Share-1", name: "Sam")]
        let copies = [copy("sam", "Share-1", Self.r1, .transcript, day: 2, overview: " Planned it. ", start: "Hi"),
                      copy("sam", "Share-1", Self.r2, .transcript, day: 1, overview: "  ", start: "Hi")]
        let items = SharedListModel.items(copies, senders: senders)[0].items
        #expect(items.map(\.preview) == ["Planned it.", "Hi"])
        #expect(items.map(\.previewIsOverview) == [true, false])
    }

    /// Two zones of one owner share a recording: the higher level is shown whichever comes first, then the lower key.
    @Test func theHigherLevelWinsInEitherOrderThenTheKey() {
        let senders = [SharedSenderItem(ownerKey: "sam", zoneName: "Share-1", name: "Sam"),
                       SharedSenderItem(ownerKey: "sam", zoneName: "Share-2", name: "Sam")]
        let high = copy("sam", "Share-2", Self.r1, .audio, day: 1), low = copy("sam", "Share-1", Self.r1, .summary, day: 1)
        for order in [[high, low], [low, high]] {
            #expect(SharedListModel.items(order, senders: senders)[0].items.map(\.zoneName) == ["Share-2"])
        }
        let a = copy("sam", "Share-1", Self.r1, .transcript, day: 1), b = copy("sam", "Share-2", Self.r1, .transcript, day: 1)
        for order in [[a, b], [b, a]] {
            #expect(SharedListModel.items(order, senders: senders)[0].items.map(\.key) == [a.key], "a tie goes to the key")
        }
        let unknown = copy("sam", "Share-1", Self.r1, nil, day: 1), known = copy("sam", "Share-2", Self.r1, .summary, day: 1)
        for order in [[unknown, known], [known, unknown]] {
            #expect(SharedListModel.items(order, senders: senders)[0].items.map(\.level) == [.summary])
        }
    }
}

/// Where a shared copy's audio is (`sharing-ui.md` "Kit types"), and the banner's words per platform: its own waits,
/// never "sync paused".
@Suite("Sharing UI: shared audio")
struct SharedAudioStateTests {
    let file = URL(fileURLWithPath: "/tmp/x.m4a")

    @Test func stateFollowsTheLevelTheCloudAndTheFile() {
        func make(_ level: ShareLevel?, cloud: Bool = true, file: URL? = nil, format: String? = "aac-lc/16000/1",
                  progress: Double? = nil, failed: Bool = false) -> SharedAudioState {
            SharedAudioState.make(level: level, audioInCloud: cloud, bytes: 14_000_000, file: file, format: format,
                                  progress: progress, failed: failed, wait: .network)
        }
        #expect(make(.transcript, file: file) == .none, "below the audio level there is no audio")
        #expect(make(nil) == .none)
        #expect(make(.audio, cloud: false) == .notArrived)
        #expect(make(.audio) == .inICloud(bytes: 14_000_000, wait: .network))
        #expect(make(.audio, progress: 0.5) == .downloading(0.5))
        #expect(make(.audio, failed: true) == .failed)
        #expect(make(.audio, file: file) == .local(file))
        #expect(make(.audio, file: file).playableURL == file)
        #expect(make(.audio, format: "opus/48000/2") == .needsUpdate)
    }

    @Test func bannerWordsPerPlatformWithoutSyncPaused() {
        let phone = DeviceCopy(platform: .iPhone), mac = DeviceCopy(platform: .mac)
        let inCloud = SharedAudioState.inICloud(bytes: 14_000_000, wait: .network)
        #expect(phone.sharedAudioBanner(inCloud) == AudioBannerCopy(text: "Audio is in iCloud (14 MB). It downloads on Wi-Fi.",
                                                                     action: .downloadNow))
        #expect(mac.sharedAudioBanner(inCloud)?.text == "Audio is in iCloud (14 MB). It downloads on Wi-Fi or Ethernet.")
        #expect(phone.sharedAudioBanner(.inICloud(bytes: 14_000_000, wait: .lowPower))?.text
                == "Audio is in iCloud (14 MB). It downloads when Low Power Mode is off.")
        #expect(phone.sharedAudioBanner(.inICloud(bytes: 14_000_000, wait: .room))
                == AudioBannerCopy(text: "There isn't enough storage on this iPhone to download the audio (14 MB).",
                                   action: .tryAgain))
        #expect(phone.sharedAudioBanner(.inICloud(bytes: 14_000_000, wait: .queued))
                == AudioBannerCopy(text: "Audio is in iCloud (14 MB) and downloads shortly.", action: .downloadNow))
        #expect(phone.sharedAudioBanner(.notArrived)?.text == "The audio hasn't arrived yet.")
        #expect(phone.sharedAudioBanner(.downloading(0.42))?.text == "Downloading audio… 42%")
        #expect(phone.sharedAudioBanner(.failed)?.action == .tryAgain)
        #expect(phone.sharedAudioBanner(.needsUpdate)?.text == "Update Transcribe to play this audio.")
        #expect(phone.sharedAudioBanner(.none) == nil && phone.sharedAudioBanner(.local(file)) == nil)
        let all: [SharedAudioState] = [.notArrived, inCloud, .inICloud(bytes: 1, wait: .lowPower),
                                       .inICloud(bytes: 1, wait: .room), .inICloud(bytes: 1, wait: .queued),
                                       .downloading(nil), .failed, .needsUpdate]
        for copy in [phone, mac] {
            for state in all {
                let text = copy.sharedAudioBanner(state)?.text ?? ""
                #expect(!text.lowercased().contains("sync") && !text.isEmpty, "\(state)")
            }
        }
    }
}

/// A shared copy as text (`SharedCopyText`): the sent speaker names (else "Speaker N"), the long time form for an hour
/// or more, no tags in the export header, the sent title (else the date) and a stable export folder per copy.
@Suite("Sharing UI: shared copy text")
struct SharedCopyTextTests {
    func document() -> TranscriptDocument {
        func turn(_ i: Int, _ text: String, _ key: String, _ start: Double) -> Turn {
            let range = TimeRange(start: start, end: start + 0.5)
            return Turn(id: Turn.stableID(index: i), speakerKey: key, range: range,
                        words: [TimedWord(text: text, range: range)])
        }
        let turns = [turn(0, "Hello", "S1", 1), turn(1, "Hi", "S2", 7)]
        return TranscriptDocument(words: turns.flatMap(\.words), turns: turns, asrModelID: "test")
    }

    let source = SharedCopyText.Source(copyKey: "acct|none|owner|Share-1|rec", title: "Site visit",
                                       createdAt: Date(timeIntervalSince1970: 1_800_000_000), duration: 60,
                                       speakers: [SharedSpeaker(key: "S1", ordinal: 1, colourSlot: 0, name: "Sam", auto: false),
                                                  SharedSpeaker(key: "S2", ordinal: 2, colourSlot: 1, name: nil, auto: false)])

    @Test func copyAndCopyTurnUseTheSentNames() {
        let text = SharedCopyText.copy(source, document: document(), style: .withSpeakersAndTimes, hideFillers: false)
        #expect(text.contains("Sam") && text.contains("Speaker 2") && text.contains("Hello") && text.contains("Hi"))
        let turn = SharedCopyText.copyTurn(source, turn: document().turns[1], hideFillers: false)
        #expect(turn.hasPrefix("Speaker 2 · 0:07"))
    }

    @Test func exportHasTheTitleSpeakersNoTagsAndAStableFolder() throws {
        let export = SharedCopyText.export(source, document: document(), hideFillers: false,
                                           locale: Locale(identifier: "en_AU"), timeZone: TimeZone(identifier: "Australia/Sydney")!)
        #expect(export.text.hasPrefix("Site visit"))
        #expect(export.text.contains("Speakers: Sam, Speaker 2"))
        #expect(!export.text.lowercased().contains("tags"))
        #expect(export.fileName.hasPrefix("Site visit"))
        let id = SharedCopyText.exportID(copyKey: source.copyKey)
        #expect(export.recordingID == id && SharedCopyText.exportID(copyKey: source.copyKey) == id)
        #expect(SharedCopyText.exportID(copyKey: source.copyKey + "x") != id)
        #expect(id.uuidString.dropFirst(14).first == "8", "a version 8 UUID")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shared-export-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try TranscriptExport.$temporaryRootOverride.withValue(root) {
            let url = try export.writeTemporaryFile()
            #expect(FileManager.default.fileExists(atPath: url.path))
            SharedCopyText.removeExports(copyKey: source.copyKey)
            #expect(!FileManager.default.fileExists(atPath: url.path), "removed when the copy goes")
        }
        var untitled = source
        untitled.title = nil
        let dated = SharedCopyText.export(untitled, document: document(), hideFillers: false,
                                          locale: Locale(identifier: "en_AU"), timeZone: TimeZone(identifier: "Australia/Sydney")!)
        #expect(dated.text.hasPrefix(DisplayFormat.longDate(untitled.createdAt, locale: Locale(identifier: "en_AU"),
                                                            timeZone: TimeZone(identifier: "Australia/Sydney")!)),
                "untitled: the header starts with the date line")
    }
}
