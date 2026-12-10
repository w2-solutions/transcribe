import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The summary jobs on several devices over one `FakeCloud` (`summaries-engine.md` "Decisions: the jobs",
    /// `summaries.md` "Decisions: sync"): the hand-off from a phone that cannot make summaries to a Mac that can, the
    /// 30-minute wait for a capable phone, the first summary in iCloud kept everywhere, a late device that never
    /// overwrites it, a recording whose speakers arrive in a later page of the same fetch, and the retry once by another
    /// model. Each device runs its own jobs and heartbeat (`FakeDevice.startSummaries`), so the `Device` records the
    /// planner and the waits read come through sync as in the apps.
    @Suite("Sync: summary jobs on two devices")
    @MainActor
    struct SyncSummaryJobsTests {
        /// A phone (iPhone, channel `iphone`) and a Mac on one cloud, account and clock, neither syncing yet.
        @MainActor
        struct Pair {
            let cloud = FakeCloud()
            let clock = TestClock()
            let phone: FakeDevice
            let mac: FakeDevice

            init() throws {
                phone = try FakeDevice("phone", cloud: cloud, channel: CaptureChannel.iphone, clock: clock, platform: .iPhone)
                mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, clock: clock, platform: .mac)
            }

            var devices: [FakeDevice] { [phone, mac] }
            func cleanup() { phone.cleanup(); mac.cleanup() }
            func settleBoth() async { await settle([phone, mac]) }

            /// Both switch sync on and settle, so each holds the other's `Device` record.
            func join() async {
                await phone.sync.enable()
                await mac.sync.enable()
                await settleBoth()
            }

            /// The recording's summary bytes in iCloud.
            func cloudSummary(_ id: UUID) async -> Data? {
                let name = SyncRecordID(type: .recording, entityID: id).recordName
                guard case .bytes(let data)? = await cloud.record(account: "account-1", recordName: name)?.fields["summary"]
                else { return nil }
                return data
            }
        }

        /// A finished phone recording with two named speakers (Karan and Liam), made now on the test clock.
        static func record(on d: FakeDevice) throws -> UUID {
            let id = try d.record([SyncVoices.karan(1), SyncVoices.liam(2)])
            _ = try d.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: "Karan"), remember: false)
            _ = try d.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Liam"), remember: false)
            return id
        }

        static func hash(_ d: FakeDevice, _ id: UUID) throws -> String {
            SummaryInputs.make(try #require(d.recording(id))).hash
        }

        /// A generator that refuses every call while `refuse` is on.
        static func generator(context: Int, refuse: JobFlag? = nil) -> ScriptedTextGenerator {
            ScriptedTextGenerator(contextSize: context, responder: { request in
                refuse?.isOn == true ? .fail(.refusal) : ScriptedTextGenerator.defaultReply(request)
            })
        }

        // MARK: The hand-off

        @Test func macSummarisesAPhoneRecordingTheIneligiblePhoneWaitsFor() async throws {
            let p = try Pair()
            defer { p.cleanup() }
            let phoneJobs = p.phone.startSummaries(FakeLanguageProvider(behaviour: .ineligible))
            let macJobs = p.mac.startSummaries()
            #expect(phoneJobs.localCapability == .unsupported)
            #expect(macJobs.localCapability == .ready)
            await p.join()

            let id = try Self.record(on: p.phone)
            await phoneJobs.drain()
            // The phone knows the Mac has a row that is available now: it waits for it, and asks its own model nothing.
            guard case .elsewhere(.elsewhere(let info, let model, _)) = phoneJobs.status(of: try #require(p.phone.recording(id)))
            else {
                Issue.record("the phone does not wait for the Mac: \(phoneJobs.status(of: try #require(p.phone.recording(id))))")
                return
            }
            #expect(info.platform == .mac && info.id == p.mac.store.deviceRecordID && model == "Apple's model")

            await p.settleBoth()
            await macJobs.drain()
            await p.settleBoth()
            // No hand-over wait: the Mac's row is the first that can run, so the Mac made it at once.
            #expect(p.clock.date == Seeds.Dates.d)
            guard case .ready(let made)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("no summary reached the phone")
                return
            }
            #expect(made.by.channel == CaptureChannel.mac && made.by.device == p.mac.store.deviceRecordID)
            #expect(made.by.inputs == (try Self.hash(p.phone, id)))
            #expect(p.phone.recording(id)?.autoTitle == "Conversation summary")
            #expect(phoneJobs.status(of: try #require(p.phone.recording(id))) == .ready(made, update: nil))
            #expect(await p.phone.generator.requests.isEmpty)
            #expect(phoneJobs.jobsRun == 0 && macJobs.jobsRun == 1)
            #expect(await p.cloudSummary(id) == p.phone.recording(id)?.summaryData)
            expectConverged(p.devices)
        }

        /// Final review: a rename on a phone that cannot make summaries (an iPhone 15) is remade on the Mac 120 s after
        /// it arrives, not 10 minutes: the 10 minutes wait for the device that made the change to remake first, and
        /// this one never can.
        @Test func aRenameOnAnIneligiblePhoneIsRemadeOnTheMacAfterTwoMinutes() async throws {
            let p = try Pair()
            defer { p.cleanup() }
            _ = p.phone.startSummaries(FakeLanguageProvider(behaviour: .ineligible))
            let macJobs = p.mac.startSummaries()
            await p.join()
            let id = try Self.record(on: p.phone)
            await p.settleBoth()
            await macJobs.drain()
            await p.settleBoth()
            let first = try #require(p.mac.recording(id)?.summaryData)
            #expect(!macJobs.routeContext(now: p.clock.date).otherReadyDevice)

            _ = try p.phone.store.nameSpeaker(recordingID: id, key: "S2", as: .newPerson(name: "Liam Wynne"),
                                              remember: false)
            await p.settleBoth()
            await macJobs.drain()
            let changedAt = p.clock.date
            #expect(macJobs.hashes.change(id) == .init(origin: .remote, at: changedAt))
            #expect(macJobs.wakeAt == changedAt.addingTimeInterval(SummaryPolicy.localRemakeDelay))
            p.clock.advance(SummaryPolicy.localRemakeDelay - 1)
            await macJobs.drain()
            #expect(p.mac.recording(id)?.summaryData == first)
            p.clock.advance(2)
            await macJobs.drain()
            await p.settleBoth()
            guard case .ready(let remade)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("no remake reached the phone")
                return
            }
            #expect(remade.by.inputs == (try Self.hash(p.phone, id)))
            #expect(remade.by.channel == CaptureChannel.mac)
        }

        /// The ranked hand-over (`model-providers.md` D9): the phone's row is at the top of the list and available
        /// (ready, its switch on, fresh), so the Mac waits for it until its hand-over time: 20 minutes from when the Mac
        /// had the recording, plus the 2-minute stagger of the Mac's own row (second in the list), or until the phone
        /// was last seen 20 minutes ago, whichever comes first. Then the Mac makes it.
        @Test func capablePhoneRecordingIsHandedOverToTheMac() async throws {
            let p = try Pair()
            defer { p.cleanup() }
            // The phone can make summaries but went to the background after recording: its jobs do not start there.
            p.phone.inFront = false
            let phoneJobs = p.phone.startSummaries()
            let macJobs = p.mac.startSummaries()
            await p.join()
            let phoneID = try #require(p.phone.store.deviceRecordID)
            #expect(phoneJobs.ranking.moveToTop(RowRef(device: phoneID, key: .apple)) == .saved)
            await p.settleBoth()
            macJobs.ranking.refresh()
            #expect(macJobs.ranking.effective.rows.map(\.ref.device) == [phoneID, try #require(p.mac.store.deviceRecordID)])

            let id = try Self.record(on: p.phone)
            await p.settleBoth()
            await macJobs.drain()
            let r = try #require(p.mac.recording(id))
            let seen = try #require(macJobs.firstSeen[id])
            let phoneActive = try #require(try p.mac.store.deviceRow(phoneID)).activeAt
            let until = min(seen.addingTimeInterval(SummaryPolicy.handOverAfter + SummaryPolicy.staggerStep),
                            phoneActive.addingTimeInterval(SummaryPolicy.freshFor))
            #expect(r.summaryData == nil, "the phone's row comes first")
            #expect(macJobs.wakeAt == until)
            guard case .elsewhere(.elsewhere(let info, let model, let waitUntil)) = macJobs.status(of: r) else {
                Issue.record("the Mac does not wait for the phone: \(macJobs.status(of: r))")
                return
            }
            #expect(info.id == phoneID && model == "Apple's model" && waitUntil == until)
            p.clock.set(until.addingTimeInterval(-1))
            await macJobs.drain()
            #expect(p.mac.recording(id)?.summaryData == nil)
            p.clock.set(until.addingTimeInterval(1))
            await macJobs.drain()
            await p.settleBoth()
            guard case .ready(let made)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("the Mac made no summary after the wait")
                return
            }
            #expect(made.by.channel == CaptureChannel.mac)
            #expect(await p.phone.generator.requests.isEmpty)

            // Back in front, the phone (its row first) summarises its next recording itself, and the Mac, once the
            // hand-over time is over, has nothing left to do.
            p.phone.inFront = true
            #expect(p.phone.heartbeat?.noteForeground() == true, "coming to the front writes the phone's row again")
            await p.settleBoth()
            let next = try Self.record(on: p.phone)
            await p.settleBoth()
            await phoneJobs.drain()
            await p.settleBoth()
            guard case .ready(let own)? = p.mac.recording(next)?.storedSummary else {
                Issue.record("the phone's own summary did not reach the Mac")
                return
            }
            #expect(own.by.channel == CaptureChannel.iphone)
            let macRequests = await p.mac.generator.requests.count
            p.clock.advance(30 * 60 + 60)
            await macJobs.drain()
            #expect(await p.mac.generator.requests.count == macRequests)
            #expect(macJobs.jobsRun == 1)
            expectConverged(p.devices)
        }

        // MARK: First in iCloud

        @Test(arguments: [false, true])
        func bothSummariseFirstInICloudIsKeptEverywhere(macFirst: Bool) async throws {
            let p = try Pair()
            defer { p.cleanup() }
            p.phone.settings.autoSummaries = false
            p.mac.settings.autoSummaries = false
            let phoneJobs = p.phone.startSummaries()
            let macJobs = p.mac.startSummaries()
            await p.join()
            let id = try Self.record(on: p.phone)
            await p.settleBoth()

            // Both turn summaries on before either hears of the other's summary: each makes its own.
            p.phone.settings.autoSummaries = true
            await phoneJobs.drain()
            p.mac.settings.autoSummaries = true
            await macJobs.drain()
            let phoneMade = try #require(p.phone.recording(id)?.summaryData)
            let macMade = try #require(p.mac.recording(id)?.summaryData)
            #expect(phoneMade != macMade)

            let (first, second) = macFirst ? (p.mac, p.phone) : (p.phone, p.mac)
            let kept = macFirst ? macMade : phoneMade
            await first.sync.syncNow()
            #expect(await p.cloudSummary(id) == kept, "the first device's summary reached iCloud")
            await second.sync.syncNow()
            await p.settleBoth()
            #expect(await p.cloudSummary(id) == kept)
            for d in p.devices {
                #expect(d.recording(id)?.summaryData == kept, "\(d.name) holds another summary")
                #expect(d.recording(id)?.autoTitle == RecordingSummary.read(kept).autoTitle)
            }
            // Nothing is made again: the kept summary is current on both.
            let requests = (await p.phone.generator.requests.count, await p.mac.generator.requests.count)
            await phoneJobs.drain()
            await macJobs.drain()
            p.clock.advance(30 * 60 + 60)
            await phoneJobs.drain()
            await macJobs.drain()
            #expect(await p.phone.generator.requests.count == requests.0)
            #expect(await p.mac.generator.requests.count == requests.1)
            #expect(phoneJobs.jobsRun == 1 && macJobs.jobsRun == 1)
            expectConverged(p.devices)
        }

        @Test func aLateCapableDeviceNeverOverwritesTheFirst() async throws {
            let p = try Pair()
            defer { p.cleanup() }
            let phoneProvider = FakeLanguageProvider(availability: .unavailable(.appleIntelligenceOff),
                                                     generator: Self.generator(context: 4096))
            let phoneJobs = p.phone.startSummaries(phoneProvider)
            let macJobs = p.mac.startSummaries()
            #expect(phoneJobs.localCapability == .appleIntelligenceOff)
            await p.join()
            // The phone's row is first in the list: once it is ready it makes the phone's recordings itself.
            let phoneRow = RowRef(device: try #require(p.phone.store.deviceRecordID), key: .apple)
            #expect(phoneJobs.ranking.moveToTop(phoneRow) == .saved)
            await p.settleBoth()

            // The Mac summarises (the phone's row is not ready); the phone turns Apple Intelligence on afterwards and
            // leaves the summary alone.
            let id = try Self.record(on: p.phone)
            await p.settleBoth()
            await macJobs.drain()
            await p.settleBoth()
            let first = try #require(p.mac.recording(id)?.summaryData)
            #expect(p.phone.recording(id)?.summaryData == first)
            phoneProvider.setAvailability(.available)
            await phoneJobs.drain()
            #expect(phoneJobs.localCapability == .ready)
            #expect(await p.phone.generator.requests.isEmpty)
            #expect(p.phone.recording(id)?.summaryData == first)

            // A phone that became capable after the Mac's summary reached iCloud, but before it fetched it, makes one
            // of its own; its next fetch replaces it with the one already in iCloud, and nothing goes back.
            phoneProvider.setAvailability(.unavailable(.appleIntelligenceOff))
            phoneJobs.refreshCapability()
            // A row that left ready is reported so after 120 s (`ModelReporter.leaveReadyAfter`), at the poll tick.
            p.clock.advance(ModelReporter.leaveReadyAfter + 1)
            p.phone.jobs.reporter?.flush()
            let late = try Self.record(on: p.phone)
            await p.phone.sync.syncNow()
            await p.mac.sync.syncNow()
            await macJobs.drain()
            await p.mac.sync.syncNow()
            let macMade = try #require(await p.cloudSummary(late))
            #expect(p.phone.recording(late)?.summaryData == nil)
            phoneProvider.setAvailability(.available)
            await phoneJobs.drain()
            let phoneMade = try #require(p.phone.recording(late)?.summaryData)
            let phoneAsked = await p.phone.generator.requests.count
            #expect(phoneMade != macMade && phoneAsked > 0)
            await p.phone.sync.syncNow()
            await p.settleBoth()
            #expect(await p.cloudSummary(late) == macMade)
            #expect(p.phone.recording(late)?.summaryData == macMade)
            #expect(p.mac.recording(late)?.summaryData == macMade)
            #expect(p.phone.recording(id)?.summaryData == first)
            expectConverged(p.devices)
        }

        // MARK: A recording whose speakers come later

        @Test func speakersInASecondPageDelayTheFirstSummary() async throws {
            let cloud = FakeCloud()
            let clock = TestClock()
            // The phone made the recording and named its speakers; it is injected into iCloud, recording first.
            let source = try FakeDevice("source", cloud: cloud, channel: CaptureChannel.iphone, clock: clock)
            let mac = try FakeDevice("mac", cloud: cloud, channel: CaptureChannel.mac, clock: clock, platform: .mac)
            defer { source.cleanup(); mac.cleanup() }
            let id = try Self.record(on: source)
            let records = try SyncSnapshot.records(source.context)
            await mac.sync.enable()
            let jobs = mac.startSummaries()
            #expect(!mac.sync.awaitsBackfill, "the run's first fetch has ended")
            let recordingName = SyncRecordID(type: .recording, entityID: id).recordName
            for record in records.filter({ $0.id.recordName == recordingName }) + records.filter({ $0.id.recordName != recordingName }) {
                await cloud.inject(account: "account-1", record)
            }

            // One record per page: between the recording and its speakers, the Mac's jobs run and must wait.
            @MainActor final class Seen { var pages = 0; var withoutSpeakers = 0 }
            let seen = Seen()
            await mac.transport.setFetchPageSize(1)
            await mac.transport.setPageHook { _ in
                seen.pages += 1
                guard let r = mac.recording(id) else { return }
                await jobs.drain()
                if r.speakers.filter(\.hasName).count < 2 { seen.withoutSpeakers += 1 }
                #expect(!mac.sync.isSettled(recordingID: id), "a fetch is in flight")
                #expect(r.summaryData == nil, "summarised before every speaker arrived")
                #expect(jobs.status(of: r) == .held(.namesChanging))
            }
            await mac.sync.syncNow()
            await mac.transport.setPageHook(nil)
            await jobs.drain()
            #expect(seen.pages == records.count)
            #expect(seen.withoutSpeakers > 0, "the recording never arrived ahead of its speakers")

            guard case .ready(let made)? = mac.recording(id)?.storedSummary else {
                Issue.record("no summary once the speakers arrived")
                return
            }
            #expect(made.by.inputs == (try Self.hash(mac, id)))
            #expect(made.by.inputs == (try Self.hash(source, id)), "the same inputs as on the phone")
            #expect(jobs.jobsRun == 1, "one summary, made once, with the names")
            let prompts = await mac.generator.requests.map(\.prompt).joined(separator: "\n")
            #expect(prompts.contains("Karan:") && prompts.contains("Liam:"))
            #expect(!prompts.contains("Speaker:") && !prompts.contains("Speaker 1:"))
        }

        // MARK: Speakers replaced on another device

        /// A recording separated again on the phone arrives on the Mac as new speakers (one save) and the old ones'
        /// deletions (a later save of the same fetch). The Mac's hash of the inputs must follow the deletions too, or it
        /// keeps a hash read while both sets of speakers were there and never remakes the stale summary.
        @Test func speakersReplacedByAFetchMakeTheSummaryStale() async throws {
            let p = try Pair()
            defer { p.cleanup() }
            p.phone.startSummaries(FakeLanguageProvider(behaviour: .ineligible))
            let macJobs = p.mac.startSummaries()
            await p.join()
            let id = try Self.record(on: p.phone)
            await p.settleBoth()
            await macJobs.drain()
            await p.settleBoth()
            let first = try #require(p.mac.recording(id)?.storedSummary.summary)

            // Separated again on the phone: one new, unnamed speaker replaces Karan and Liam.
            try p.phone.store.setStage(.separating, queueReason: nil, for: id)
            try p.phone.store.checkpointSeparation(
                id: id, document: WP3Docs.speakers(SeedContent.conversationB),
                speakers: [WP3Docs.draft("S1", 1, clean: 12, vector: SyntheticVoices.vector(near: .stranger, cosine: 0.9, variant: 40))])
            try p.phone.matchLikeThePipeline(id)
            await p.phone.sync.syncNow()
            // The Mac hashes between the fetch's saves, as its jobs may whenever a save lands.
            await p.mac.transport.setPageHook { _ in await macJobs.hashes.settle() }
            await p.mac.sync.syncNow()
            await p.mac.transport.setPageHook(nil)
            await macJobs.drain()
            let current = try Self.hash(p.mac, id)
            #expect(current != first.by.inputs, "the inputs changed")
            #expect(macJobs.hashes.entry(id)?.hash == current, "the Mac's hash follows the deleted speakers")
            p.clock.advance(SummaryPolicy.remoteRemakeDelay + 1)
            await macJobs.drain()
            await p.settleBoth()
            #expect(p.mac.recording(id)?.storedSummary.summary?.by.inputs == current, "remade from the new inputs")
            #expect(p.phone.recording(id)?.storedSummary.summary?.by.inputs == current)
            expectConverged(p.devices)
        }

        /// Separated again on both devices at once: sync keeps both new sets of speakers, so the recording has two
        /// speakers with the key S1, and each store returns them in its own order. The inputs must name the turns
        /// alike on both (the smallest id wins), or each device finds the other's summary stale and they remake it
        /// back and forth for ever (seen in `randomRunWithSummariesConverges`, seed 3).
        @Test func oneKeyTwoSpeakersHashTheSameEverywhere() async throws {
            let p = try Pair()
            defer { p.cleanup() }
            let phoneJobs = p.phone.startSummaries()
            let macJobs = p.mac.startSummaries()
            p.phone.summariesBusy = true
            p.mac.summariesBusy = true
            await p.join()
            let id = try Self.record(on: p.phone)
            await p.settleBoth()
            for (d, variant, name) in [(p.phone, 40, "Ana"), (p.mac, 41, "Bo")] {
                try d.store.setStage(.separating, queueReason: nil, for: id)
                try d.store.checkpointSeparation(
                    id: id, document: WP3Docs.speakers(SeedContent.conversationB),
                    speakers: [WP3Docs.draft("S1", 1, clean: 12, vector: SyntheticVoices.vector(near: .stranger, cosine: 0.9,
                                                                                                 variant: variant))])
                try d.matchLikeThePipeline(id)
                _ = try d.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: name), remember: false)
            }
            await p.settleBoth()
            let onPhone = try #require(p.phone.recording(id)), onMac = try #require(p.mac.recording(id))
            #expect(onPhone.speakers.filter { $0.key == "S1" }.count == 2, "both sets of speakers were kept")
            let first = try #require(onPhone.speakers.filter { $0.key == "S1" }.min { $0.id.uuidString < $1.id.uuidString })
            let hash = try Self.hash(p.phone, id)
            #expect(try Self.hash(p.mac, id) == hash)
            #expect(SummaryInputs.make(onMac).lines.first?.speaker == first.displayName)
            // Both make or remake it, the first in iCloud is kept, and then nothing is made again.
            p.phone.summariesBusy = false
            p.mac.summariesBusy = false
            for _ in 0..<3 {
                p.clock.advance(30 * 60 + 60)
                await phoneJobs.drain()
                await macJobs.drain()
                await p.settleBoth()
            }
            let runs = phoneJobs.jobsRun + macJobs.jobsRun
            p.clock.advance(30 * 60 + 60)
            await phoneJobs.drain()
            await macJobs.drain()
            #expect(phoneJobs.jobsRun + macJobs.jobsRun == runs, "a summary is remade again and again")
            #expect(p.mac.recording(id)?.storedSummary.summary?.by.inputs == hash)
            expectConverged(p.devices)

            // Renaming that speaker on either device renames the one the inputs read (the smallest id, as everywhere a
            // key is resolved), so the inputs change and the summary is remade with the new name on both.
            for (d, name) in [(p.mac, "Sam"), (p.phone, "Tom")] {
                let before = try Self.hash(d, id)
                _ = try d.store.nameSpeaker(recordingID: id, key: "S1", as: .newPerson(name: name), remember: false)
                let renamed = try #require(d.recording(id))
                #expect(renamed.speaker("S1")?.id == first.id, "naming resolves the key to the smallest id")
                #expect(SummaryInputs.make(renamed).lines.first?.speaker == name)
                let after = try Self.hash(d, id)
                #expect(after != before, "the rename changed the inputs")
                await p.settleBoth()
                #expect(try Self.hash(p.phone, id) == after && Self.hash(p.mac, id) == after)
                for _ in 0..<3 {
                    p.clock.advance(SummaryPolicy.remoteRemakeDelay + SummaryPolicy.localRemakeDelay + 60)
                    await phoneJobs.drain()
                    await macJobs.drain()
                    await p.settleBoth()
                }
                #expect(p.mac.recording(id)?.storedSummary.summary?.by.inputs == after, "remade with \(name)")
                #expect(p.phone.recording(id)?.storedSummary.summary?.by.inputs == after)
                expectConverged(p.devices)
            }
        }

        // MARK: Retry once by another model

        @Test func aDeclinedIsRetriedOnceByAnotherModel() async throws {
            let p = try Pair()
            defer { p.cleanup() }
            // A 4K phone model that refuses everything, and an 8K Mac model that refuses only while told to.
            let phoneJobs = p.phone.startSummaries(FakeLanguageProvider(
                generator: ScriptedTextGenerator(contextSize: 4096, responder: { _ in .fail(.refusal) })))
            let macRefuses = JobFlag()
            let macJobs = p.mac.startSummaries(FakeLanguageProvider(generator: Self.generator(context: 8192, refuse: macRefuses)))
            await p.join()
            // The phone's row is first in the list, so the phone tries first.
            #expect(phoneJobs.ranking.moveToTop(RowRef(device: try #require(p.phone.store.deviceRecordID), key: .apple))
                    == .saved)
            await p.settleBoth()

            let id = try Self.record(on: p.phone)
            await p.phone.sync.syncNow()
            await phoneJobs.drain()
            guard case .declined(let declined)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("the phone's model did not decline")
                return
            }
            #expect(declined.by.model == "fake.4096" && declined.declined == .refused)
            await p.settleBoth()
            await macJobs.drain()
            await p.settleBoth()
            guard case .ready(let made)? = p.phone.recording(id)?.storedSummary else {
                Issue.record("the Mac's ready summary did not replace the decline")
                return
            }
            #expect(made.by.model == "fake.8192" && made.by.channel == CaptureChannel.mac)
            #expect(p.mac.recording(id)?.summaryData == p.phone.recording(id)?.summaryData)
            #expect(await p.cloudSummary(id) == p.phone.recording(id)?.summaryData)
            #expect(phoneJobs.jobsRun == 1 && macJobs.jobsRun == 1)

            // The Mac's model declines the next one too: its decline is never written, and it never tries again.
            macRefuses.set(true)
            let next = try Self.record(on: p.phone)
            await p.phone.sync.syncNow()
            await phoneJobs.drain()
            let phoneDeclined = try #require(p.phone.recording(next)?.summaryData)
            await p.settleBoth()
            await macJobs.drain()
            await p.settleBoth()
            #expect(macJobs.jobsRun == 2, "the Mac tried once")
            #expect(p.mac.recording(next)?.summaryDeclinedHere == (try Self.hash(p.mac, next)))
            #expect(p.mac.recording(next)?.summaryData == phoneDeclined)
            #expect(p.phone.recording(next)?.summaryData == phoneDeclined)
            #expect(await p.cloudSummary(next) == phoneDeclined)
            let requests = await p.mac.generator.requests.count
            macJobs.pump()
            await macJobs.drain()
            p.clock.advance(3600)
            await macJobs.drain()
            #expect(await p.mac.generator.requests.count == requests)
            #expect(macJobs.failures.isEmpty)
            expectConverged(p.devices)
        }
    }
}
