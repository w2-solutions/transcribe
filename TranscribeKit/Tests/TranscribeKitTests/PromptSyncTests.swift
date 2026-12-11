import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

extension SyncSuites {
    /// The summary instructions across devices (`model-providers.md` D25, blueprint §7 "Where it lives"): an edit on
    /// one device is what the other device's jobs summarise with; Reset to Default reaches the other device as the
    /// default; an edit never remakes a summary; and the instructions never cross to another Apple Account.
    @Suite("Sync: the summary instructions on two devices")
    @MainActor
    struct PromptSyncTests {
        typealias Pair = SyncModelListTests.Pair
        static let custom = "Lead with the decisions. Name who will do each action."
        static let notesLine = "When taking notes, keep what these instructions ask for:"

        /// The last request of `purpose` the generator had.
        static func last(_ purpose: GenerationPurpose, of g: ScriptedTextGenerator) async -> GenerationRequest? {
            await g.requests.last { $0.purpose == purpose }
        }

        static func summary(_ d: FakeDevice, _ id: UUID) -> RecordingSummary? {
            guard case .ready(let s)? = d.recording(id)?.storedSummary else { return nil }
            return s
        }

        /// The phone sets the instructions; the Mac, top of the list, makes the phone's recording with them. Then the
        /// Mac resets them: the next summary uses the default, and the first one is not remade.
        @Test func anEditOnOneDeviceIsUsedByTheOtherAndResetGivesTheDefault() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            await p.order([p.mApple, p.pApple], on: p.mac)
            #expect(p.phoneJobs.ranking.setPrompt("  \(Self.custom)\n") == .saved)
            await p.settleBoth()
            #expect(p.macJobs.ranking.promptText == Self.custom)
            #expect(p.macJobs.ranking.promptIsCustom)

            let first = try SyncModelListTests.record(on: p.phone)
            await p.phoneJobs.drain()
            await p.settleBoth()
            await p.macJobs.drain()
            await p.settleBoth()
            let made = try #require(Self.summary(p.phone, first), "no summary reached the phone")
            #expect(made.by.device == p.macID)
            #expect(made.by.promptVersion == SummaryPrompts.promptVersion && made.by.promptVersion == 4)
            #expect(made.by.prompt == SummaryPrompts.promptID(Self.custom) && made.by.prompt != nil)
            // The Mac's model got the phone's instructions: in the notes, and in the draft's guidance block.
            let notes = try #require(await Self.last(.notes, of: p.mac.generator))
            #expect(notes.instructions.contains("\(Self.notesLine) \"\(Self.custom)\""))
            let draft = try #require(await Self.last(.draft, of: p.mac.generator))
            #expect(draft.instructions == SummaryPrompts.draftInstructions(language: nil, guidance: Self.custom))
            #expect(await p.phone.generator.requests.isEmpty)

            // Reset to Default on the Mac: both read the default (nil).
            #expect(p.macJobs.ranking.resetPrompt() == .saved)
            await p.settleBoth()
            #expect(p.phoneJobs.ranking.promptText == nil && !p.phoneJobs.ranking.promptIsCustom)
            #expect(p.phoneJobs.ranking.promptEditorText == SummaryPrompts.defaultGuidance)
            #expect(await p.cloudChoices(p.macID)?.prompt?.text == nil)
            // Nothing is remade for the edit: the first summary keeps its instructions' id.
            await p.macJobs.drain()
            await p.phoneJobs.drain()
            await p.settleBoth()
            #expect(p.macJobs.jobsRun == 1 && p.phoneJobs.jobsRun == 0)
            #expect(Self.summary(p.phone, first)?.by.prompt == made.by.prompt)

            // The next recording is made with the default.
            let second = try SyncModelListTests.record(on: p.phone)
            await p.phoneJobs.drain()
            await p.settleBoth()
            await p.macJobs.drain()
            await p.settleBoth()
            let next = try #require(Self.summary(p.phone, second), "no second summary")
            #expect(next.by.device == p.macID && next.by.prompt == nil && next.by.promptVersion == 4)
            let defaultNotes = try #require(await Self.last(.notes, of: p.mac.generator))
            #expect(!defaultNotes.instructions.contains(Self.notesLine))
            let defaultDraft = try #require(await Self.last(.draft, of: p.mac.generator))
            #expect(defaultDraft.instructions == SummaryPrompts.draftInstructions(language: nil))
            #expect(defaultDraft.instructions.contains("\"\(SummaryPrompts.defaultGuidance)\""))
            expectConverged(p.devices)
        }

        /// Saving the default text (or an empty one) stores the default, never a copy of it: no id on the summaries.
        @Test func savingTheDefaultTextStoresTheDefault() async throws {
            let p = try await Pair()
            defer { p.cleanup() }
            #expect(p.macJobs.ranking.setPrompt(SummaryPrompts.defaultGuidance + "\n") == .saved)
            await p.settleBoth()
            #expect(p.phoneJobs.ranking.promptText == nil)
            #expect(await p.cloudChoices(p.macID)?.prompt?.text == nil)
            #expect(p.phoneJobs.ranking.setPrompt("x\u{0}") == .saved)
            await p.settleBoth()
            #expect(p.macJobs.ranking.promptText == "x")
            #expect(p.phoneJobs.ranking.setPrompt(" \n ") == .saved)
            await p.settleBoth()
            #expect(p.macJobs.ranking.promptText == nil)
        }

        /// D29: a Mac's instructions on one Apple Account are not used once it joins another; back on the first, they
        /// are again.
        @Test func theInstructionsDoNotCrossAnAccountChange() async throws {
            let mac = try FakeDevice("solo", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
            defer { mac.cleanup() }
            let jobs = mac.startSummaries()
            await mac.sync.enable()
            await settle([mac])
            #expect(jobs.ranking.setPrompt(Self.custom) == .saved)
            await settle([mac])
            let first = try SyncModelListTests.record(on: mac)
            await settle([mac])
            await jobs.drain()
            #expect(Self.summary(mac, first)?.by.prompt == SummaryPrompts.promptID(Self.custom))

            // Another Apple Account: the first account's instructions are not used there.
            await mac.transport.signIn("account-2")
            #expect(mac.sync.status == .paused(.accountChanged))
            await mac.sync.resolveAccountChange(merge: true)
            await settle([mac], account: "account-2")
            jobs.ranking.refresh()
            #expect(jobs.ranking.promptText == nil)
            let second = try SyncModelListTests.record(on: mac)
            await settle([mac], account: "account-2")
            await jobs.drain()
            let made = try #require(Self.summary(mac, second), "no summary on the second account")
            #expect(made.by.prompt == nil)
            let draft = try #require(await Self.last(.draft, of: mac.generator))
            #expect(!draft.instructions.contains(Self.custom))
            #expect(draft.instructions == SummaryPrompts.draftInstructions(language: nil))
            // The first summary keeps the id it was made with.
            #expect(Self.summary(mac, first)?.by.prompt == SummaryPrompts.promptID(Self.custom))

            // Back on the first account, its instructions are used again.
            await mac.transport.signIn("account-1")
            await mac.sync.resolveAccountChange(merge: true)
            await settle([mac])
            jobs.ranking.refresh()
            #expect(jobs.ranking.promptText == Self.custom)
            let third = try SyncModelListTests.record(on: mac)
            await settle([mac])
            await jobs.drain()
            #expect(Self.summary(mac, third)?.by.prompt == SummaryPrompts.promptID(Self.custom))
        }
    }
}
