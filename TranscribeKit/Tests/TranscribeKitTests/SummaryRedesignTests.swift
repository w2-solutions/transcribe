import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Summary section's redesign (Liam, 2026-12-11; `summaries-ui.md` "Decisions: the Summary section"): the
/// provenance line, "Summarise again with" (`SummaryModelMenu`), the line for a chosen model that was not ready, what
/// Show more says it hides, and the default instructions without a number of points. Pure values only; the pinned job
/// itself is `SummaryJobsPinTests`.
@Suite struct SummaryRedesignTests {
    static let now = Date(timeIntervalSince1970: 1_795_000_000)
    static let me = UUID(uuidString: "00000000-0000-0000-0000-0000000000AB")!
    static let otherMac = UUID(uuidString: "00000000-0000-0000-0000-0000000000AC")!
    static let qwen = ModelKey.local(.ollama, "qwen3:14b")
    static let gemma = ModelKey.local(.lmstudio, "gemma-3-12b")
    static let phone = DeviceCopy(platform: .iPhone)
    static let mac = DeviceCopy(platform: .mac)

    static func by(device: UUID = me, channel: String = "mac", provider: String = "localServer",
                   model: String = "qwen3:14b") -> RecordingSummary.Provenance {
        .init(device: device, channel: channel, provider: provider, model: model, inputs: "h", promptVersion: 3,
              madeAt: now, how: .auto)
    }

    static func summary(_ by: RecordingSummary.Provenance = by(), keyPoints: [String] = ["A point."],
                        decisions: [String] = [], actions: [RecordingSummary.ActionItem] = []) -> RecordingSummary {
        .ready(title: "Testing", overview: "Karan and Liam tested the app.", keyPoints: keyPoints, decisions: decisions,
               actionItems: actions, method: .plainText, by: by)
    }

    static func row(_ key: ModelKey, device: UUID = me, status: RowStatus? = .ready) -> ListedRow {
        let snapshot = DeviceSnapshot(id: device, platform: .mac, createdAt: now, activeAt: now)
        return ListedRow(ref: RowRef(device: device, key: key), device: snapshot, status: status, reported: true,
                         readySince: now, firstReported: now, displayModel: ModelList.displayModel(key), identity: nil,
                         isThisDevice: device == me, explicit: true)
    }

    // MARK: Provenance

    @Test func theProvenanceLineNamesTheExactModelAndThePlace() {
        #expect(Self.mac.summaryProvenance(device: Self.me, channel: "mac", selfDeviceID: Self.me, model: "qwen3:14b")
                == "qwen3:14b · this Mac")
        #expect(Self.mac.summaryProvenance(device: Self.otherMac, channel: "iphone", selfDeviceID: Self.me,
                                           model: "Apple's model") == "Apple's model · your iPhone")
        #expect(Self.mac.summaryProvenance(device: Self.otherMac, channel: "mac", selfDeviceID: Self.me,
                                           model: "qwen3:14b") == "qwen3:14b · your other Mac")
        #expect(Self.phone.summaryProvenance(device: Self.otherMac, channel: "watch", selfDeviceID: Self.me,
                                             model: "qwen3:14b") == "qwen3:14b · another device")
        // A provider this build does not know: the place only.
        #expect(Self.phone.summaryProvenance(device: Self.otherMac, channel: "mac", selfDeviceID: Self.me)
                == "Made on your Mac")
        // The sentence VoiceOver reads, and the old line built on it.
        #expect(Self.mac.summaryMadeBy(device: Self.me, channel: "mac", selfDeviceID: Self.me, model: "qwen3:14b")
                == "Made by qwen3:14b on this Mac.")
        #expect(Self.mac.summaryMadeOn(device: Self.me, channel: "mac", selfDeviceID: Self.me, model: "qwen3:14b")
                == "Made by qwen3:14b on this Mac. Check important details in the transcript.")
    }

    @Test func aReadySummaryShowsTheExactModelFromItsProvenance() throws {
        let m = try #require(SummarySectionModel.make(status: .ready(Self.summary(), update: nil), copy: Self.mac,
                                                      selfDeviceID: Self.me, now: Self.now))
        // `by.model` as stored, the model server's exact id.
        #expect(m.provenance == "qwen3:14b · this Mac")
        #expect(m.madeOn == "Made by qwen3:14b on this Mac.")
        let apple = Self.summary(Self.by(device: Self.otherMac, channel: "iphone", provider: "apple", model: "apple.core3"))
        let n = try #require(SummarySectionModel.make(status: .ready(apple, update: nil), copy: Self.mac,
                                                      selfDeviceID: Self.me, now: Self.now))
        #expect(n.provenance == "Apple's model · your iPhone")
    }

    @Test func theSendersSummaryNamesTheSendersDevice() {
        let sent = Self.by(device: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, channel: "mac")
        let line = Self.phone.sharedSummaryProvenance(sent, sender: "Sam", selfDeviceID: Self.me)
        #expect(line.line == "qwen3:14b · Sam's Mac")
        #expect(line.spoken == "Made by qwen3:14b on Sam's Mac.")
        let odd = Self.phone.sharedSummaryProvenance(Self.by(channel: "watch", provider: "apple", model: "x"), sender: "Sam",
                                                     selfDeviceID: Self.me)
        #expect(odd.line == "Apple's model · Sam's device")
        // The recipient's own: as the user's own section says it.
        let own = Self.phone.sharedSummaryProvenance(Self.by(device: Self.me, channel: "iphone", provider: "apple",
                                                             model: "apple.core3"), sender: nil, selfDeviceID: Self.me)
        #expect(own.line == "Apple's model · this iPhone")
        #expect(own.spoken == "Made by Apple's model on this iPhone.")
    }

    // MARK: Summarise again with

    @Test func theMenuListsThisDevicesReadyModelsInOrderWithTheCurrentOneChecked() {
        let rows = [Self.row(Self.qwen), Self.row(.apple, device: Self.otherMac), Self.row(.apple),
                    Self.row(Self.gemma, status: .notRunning), Self.row(.unknown("hosted?x"))]
        let menu = SummaryModelMenu.make(rows: rows, status: .ready(Self.summary(), update: nil))
        #expect(menu.items.map(\.title) == ["qwen3:14b", "Apple's model"])
        #expect(menu.items.map(\.row) == [RowRef(device: Self.me, key: Self.qwen), RowRef(device: Self.me, key: .apple)])
        #expect(menu.items.map(\.isCurrent) == [true, false])
        #expect(menu.showsMenu && menu.moreMenu == .submenu)
    }

    @Test func aSummaryMadeOnAnotherDeviceChecksNothing() {
        let rows = [Self.row(Self.qwen), Self.row(.apple)]
        let elsewhere = Self.summary(Self.by(device: Self.otherMac))
        let menu = SummaryModelMenu.make(rows: rows, status: .ready(elsewhere, update: nil))
        #expect(menu.items.count == 2 && !menu.items.contains(where: \.isCurrent))
        // Apple's model checks for its own provider kinds (the fake's too), only on this device.
        let byApple = Self.summary(Self.by(provider: "apple", model: "apple.core3"))
        #expect(SummaryModelMenu.make(rows: rows, status: .ready(byApple, update: nil)).items.map(\.isCurrent)
                == [false, true])
        #expect(SummaryModelMenu.made(RowRef(device: Self.me, key: .apple), by: Self.by(provider: "fake", model: "f")))
        #expect(!SummaryModelMenu.made(RowRef(device: Self.me, key: Self.qwen), by: Self.by(model: "qwen3:8b")))
    }

    @Test func oneReadyModelIsAMenuOnTheLineAndOnePlainItemInMore() {
        let menu = SummaryModelMenu.make(rows: [Self.row(.apple)], status: .ready(Self.summary(), update: nil))
        #expect(menu.items.count == 1 && menu.showsMenu && menu.moreMenu == .single)
    }

    @Test func nothingIsOfferedWithoutAReadyModelHereOrWhileItCantBeMadeAgain() {
        let notReady = [Self.row(Self.qwen, status: .notRunning), Self.row(.apple, device: Self.otherMac)]
        let none = SummaryModelMenu.make(rows: notReady, status: .ready(Self.summary(), update: nil))
        #expect(none.items.isEmpty && !none.showsMenu && none.moreMenu == .none)
        let rows = [Self.row(Self.qwen)]
        for status: SummaryStatus? in [nil, .ready(Self.summary(), update: .updating(.preparing)), .making(.preparing),
                                       .newer, .unreadable, .tooShort, SummaryStatus.none] {
            #expect(SummaryModelMenu.make(rows: rows, status: status).items.isEmpty, "\(String(describing: status))")
        }
        // Without a summary on screen (off, declined, waiting) ⋯ still offers it, with nothing checked.
        let off = SummaryModelMenu.make(rows: rows, status: .off(canSummarise: true))
        #expect(off.moreMenu == .single && off.items.map(\.isCurrent) == [false])
    }

    // MARK: A chosen model that was not ready

    @Test func aChosenModelNotReadyIsNamedUnderTheSummaryItWasAskedOver() throws {
        let s = Self.summary()
        let miss = SummaryPinMiss(row: RowRef(device: Self.me, key: Self.qwen), model: "qwen3:14b", over: s.by)
        let m = try #require(SummarySectionModel.make(status: .ready(s, update: nil), copy: Self.mac,
                                                      selfDeviceID: Self.me, now: Self.now, pinMiss: miss))
        #expect(m.summary == s && m.slug == "pinNotReady")
        #expect(m.status == .init(text: "qwen3:14b isn't ready. Pick another model or try again.", slug: "pinNotReady",
                                  action: .tryAgain))
        #expect(m.retryRow == miss.row)
        // Under a later summary it is ignored; while a run updates it, the run shows.
        let later = Self.summary(Self.by(model: "gemma"))
        let n = try #require(SummarySectionModel.make(status: .ready(later, update: nil), copy: Self.mac,
                                                      selfDeviceID: Self.me, now: Self.now, pinMiss: miss))
        #expect(n.slug == "ready" && n.status == nil && n.retryRow == nil)
        let updating = try #require(SummarySectionModel.make(status: .ready(s, update: .updating(.preparing)),
                                                             copy: Self.mac, selfDeviceID: Self.me, now: Self.now,
                                                             pinMiss: miss))
        #expect(updating.slug == "updating" && updating.retryRow == nil)
    }

    @Test func aChosenModelNotReadyWithoutASummaryReplacesTheLine() throws {
        let miss = SummaryPinMiss(row: RowRef(device: Self.me, key: .apple), model: "Apple's model", over: nil)
        let m = try #require(SummarySectionModel.make(status: .off(canSummarise: true), copy: Self.phone,
                                                      selfDeviceID: Self.me, now: Self.now, pinMiss: miss))
        #expect(m.status?.text == "Apple's model isn't ready. Pick another model or try again.")
        #expect(m.status?.action == .tryAgain && m.retryRow == miss.row && m.slug == "pinNotReady")
        // Not over a summary that arrived since, nor while it is being made.
        let ready = try #require(SummarySectionModel.make(status: .ready(Self.summary(), update: nil), copy: Self.phone,
                                                          selfDeviceID: Self.me, now: Self.now, pinMiss: miss))
        #expect(ready.slug == "ready")
        let making = try #require(SummarySectionModel.make(status: .making(.preparing), copy: Self.phone,
                                                           selfDeviceID: Self.me, now: Self.now, pinMiss: miss))
        #expect(making.slug == "summarising" && making.retryRow == nil)
    }

    /// Try again on a failure or a decline after a pinned run asks for the chosen model again; other lines ignore it.
    @Test func tryAgainKeepsTheChosenModel() throws {
        let row = RowRef(device: Self.me, key: Self.qwen)
        func make(_ status: SummaryStatus) -> SummarySectionModel? {
            SummarySectionModel.make(status: status, copy: Self.mac, selfDeviceID: Self.me, now: Self.now, lastPin: row)
        }
        #expect(make(.failed(.model, canRetry: true))?.retryRow == row)
        let declined = RecordingSummary.declined(.refused, method: .plainText, by: Self.by())
        #expect(make(.declined(declined, canRetry: true))?.retryRow == row)
        // No Try again, or another kind of line: nothing to ask for.
        #expect(make(.declined(declined, canRetry: false))?.retryRow == nil)
        #expect(make(.failed(.model, canRetry: false))?.retryRow == nil)
        #expect(make(.off(canSummarise: true))?.retryRow == nil)
        #expect(make(.ready(Self.summary(), update: nil))?.retryRow == nil)
    }

    // MARK: Show more

    @Test func showMoreSaysWhatItHides() throws {
        #expect(SummaryCopy.hiddenParts(keyPoints: 4, decisions: 1, actionItems: 2)
                == "4 key points · 1 decision · 2 action items")
        #expect(SummaryCopy.hiddenParts(keyPoints: 1, decisions: 0, actionItems: 0) == "1 key point")
        #expect(SummaryCopy.hiddenParts(keyPoints: 0, decisions: 3, actionItems: 1) == "3 decisions · 1 action item")
        #expect(SummaryCopy.hiddenParts(keyPoints: 0, decisions: 0, actionItems: 0) == nil)
        #expect(SummaryCopy.hiddenPartsSpoken(keyPoints: 4, decisions: 1, actionItems: 2)
                == "Shows 4 key points, 1 decision and 2 action items.")
        #expect(SummaryCopy.hiddenPartsSpoken(keyPoints: 0, decisions: 2, actionItems: 0) == "Shows 2 decisions.")
        // The model counts the items the view draws (blank ones left out).
        let s = Self.summary(keyPoints: ["a", " ", "b"], decisions: ["c"], actions: [.init(text: "d", owner: "Karan")])
        let m = try #require(SummarySectionModel.make(status: .ready(s, update: nil), copy: Self.mac,
                                                      selfDeviceID: Self.me, now: Self.now))
        #expect(m.hiddenParts == "2 key points · 1 decision · 1 action item")
        #expect(m.hiddenPartsSpoken == "Shows 2 key points, 1 decision and 1 action item.")
        #expect(SummaryCopy(platform: .iPhone).showMore == "Show more" && SummaryCopy(platform: .mac).showLess == "Show Less")
        #expect(SummaryCopy(platform: .iPhone).summariseAgainWith == "Summarise again with")
        #expect(SummaryCopy(platform: .mac).summariseAgainWith == "Summarise Again With")
    }

    // MARK: The default instructions

    @Test func theDefaultInstructionsSetNoNumberOfPoints() {
        let text = SummaryPrompts.defaultGuidance
        #expect(text.contains("as many as the conversation needs, most important first"))
        #expect(!text.contains("at most 7"))
        // The only number left is the title's length; the form lines and the draft name none.
        #expect(text.filter(\.isNumber) == "6")
        for form in [SummaryPrompts.labelledInstructions(language: nil), SummaryPrompts.draftInstructions(language: nil)] {
            #expect(form.contains(text))
            #expect(form.replacingOccurrences(of: text, with: "").filter(\.isNumber).isEmpty, "\(form)")
        }
    }
}
