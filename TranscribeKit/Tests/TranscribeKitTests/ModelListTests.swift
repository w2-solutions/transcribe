import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// The effective model list (`model-providers.md`, blueprint §2.2, D1 to D7, D28, D29): merged on read from the
/// counted devices' copies, reported rows in place, unlisted rows appended in D5's order, edits stamped and bounded.
@Suite("Model list")
struct ModelListTests {
    static let mac = UUID(uuidString: "A0000000-0000-4000-8000-000000000001")!
    static let phone = UUID(uuidString: "B0000000-0000-4000-8000-000000000002")!
    static let mac2 = UUID(uuidString: "C0000000-0000-4000-8000-000000000003")!
    static let t0 = Date(timeIntervalSince1970: 1_765_000_000)
    static let now = t0.addingTimeInterval(3600)

    static let qwen = ModelKey.local(.ollama, "qwen3:14b")
    static let gemma = ModelKey.local(.ollama, "gemma3:12b")

    static func ref(_ d: UUID, _ k: ModelKey) -> RowRef { RowRef(device: d, key: k) }
    static func s(_ d: UUID, _ k: ModelKey) -> String { ref(d, k).string }

    static func row(_ k: ModelKey, _ s: RowStatus = .ready, f: Date = t0) -> DeviceReport.Row {
        DeviceReport.Row(k: k.raw, s: s.rawValue, f: Int64(f.timeIntervalSince1970), p: k == .apple ? "apple" : "localServer",
                         m: k.model ?? "apple.core3")
    }

    static func device(_ id: UUID, _ platform: DevicePlatform, rows: [DeviceReport.Row]?, auto: Bool = true,
                       createdAt: Date = t0, choices: SharedChoices? = nil) -> DeviceSnapshot {
        DeviceSnapshot(id: id, platform: platform, createdAt: createdAt, activeAt: now,
                       report: rows.map { DeviceReport(auto: auto, rows: $0) }, choices: choices)
    }

    static func list(_ by: UUID, rev: Int64, _ rows: [RowRef], wait: Int = 0) -> SharedChoices.ListPart {
        .init(rev: rev, by: by, rows: rows.map(\.string), waitMin: wait)
    }

    static func effective(_ devices: [DeviceSnapshot], selfID: UUID = mac, syncOn: Bool = true) -> EffectiveList {
        ModelList.effective(selfID: selfID, devices: devices, syncOn: syncOn, now: now)
    }

    func order(_ l: EffectiveList) -> [RowRef] { l.rows.map(\.ref) }

    // MARK: Merging the copies

    @Test func theHighestStampWinsWithATieBrokenByTheWriter() {
        let a = Self.list(Self.mac, rev: 3, [Self.ref(Self.mac, .apple), Self.ref(Self.mac, Self.qwen)])
        let b = Self.list(Self.phone, rev: 4, [Self.ref(Self.mac, Self.qwen), Self.ref(Self.mac, .apple)])
        let rows = [Self.row(.apple), Self.row(Self.qwen)]
        var l = Self.effective([Self.device(Self.mac, .mac, rows: rows, choices: .init(list: a)),
                                Self.device(Self.phone, .iPhone, rows: [], choices: .init(list: b))])
        #expect(order(l) == [Self.ref(Self.mac, Self.qwen), Self.ref(Self.mac, .apple)])
        #expect(l.listStamp == .init(rev: 4, by: Self.phone) && l.maxRev == 4)
        // A tie: the larger `by` (as a string) wins, on every device alike.
        let tie = Self.list(Self.mac, rev: 4, [Self.ref(Self.mac, .apple), Self.ref(Self.mac, Self.qwen)])
        l = Self.effective([Self.device(Self.mac, .mac, rows: rows, choices: .init(list: tie)),
                            Self.device(Self.phone, .iPhone, rows: [], choices: .init(list: b))])
        #expect(l.listStamp?.by == Self.phone)
        l = Self.effective([Self.device(Self.phone, .iPhone, rows: [], choices: .init(list: b)),
                            Self.device(Self.mac, .mac, rows: rows, choices: .init(list: tie))], selfID: Self.phone)
        #expect(l.listStamp?.by == Self.phone)
    }

    @Test func listAndPromptWinnersAreIndependent() {
        let rows = [Self.row(.apple), Self.row(Self.qwen)]
        let macCopy = SharedChoices(list: Self.list(Self.mac, rev: 5, [Self.ref(Self.mac, Self.qwen)], wait: 10),
                                    prompt: .init(rev: 2, by: Self.mac, text: "Mac's"))
        let phoneCopy = SharedChoices(list: Self.list(Self.phone, rev: 3, [Self.ref(Self.mac, .apple)]),
                                      prompt: .init(rev: 6, by: Self.phone, text: "Phone's"))
        let l = Self.effective([Self.device(Self.mac, .mac, rows: rows, choices: macCopy),
                                Self.device(Self.phone, .iPhone, rows: [], choices: phoneCopy)])
        #expect(order(l).first == Self.ref(Self.mac, Self.qwen) && l.waitMinutes == 10)
        #expect(l.promptText == "Phone's" && l.promptStamp == .init(rev: 6, by: Self.phone))
        #expect(l.maxRev == 6)
    }

    @Test func marksMergePerRowSoAConcurrentReorderKeepsARemoval() {
        // The Mac removes qwen (list rev 5 without it, mark rev 5); the phone reorders at the same time (list rev 5,
        // by the phone, which wins the list and still holds qwen). The removal is kept.
        let rows = [Self.row(.apple), Self.row(Self.qwen), Self.row(Self.gemma)]
        let macCopy = SharedChoices(list: Self.list(Self.mac, rev: 5, [Self.ref(Self.mac, .apple), Self.ref(Self.mac, Self.gemma)]),
                                    marks: [Self.s(Self.mac, Self.qwen): .init(rev: 5, by: Self.mac, gone: true)])
        let phoneCopy = SharedChoices(list: Self.list(Self.phone, rev: 5, [Self.ref(Self.mac, Self.gemma), Self.ref(Self.mac, Self.qwen),
                                                                         Self.ref(Self.mac, .apple)]))
        let l = Self.effective([Self.device(Self.mac, .mac, rows: rows, choices: macCopy),
                                Self.device(Self.phone, .iPhone, rows: [], choices: phoneCopy)])
        #expect(l.listStamp?.by == Self.phone)
        #expect(order(l) == [Self.ref(Self.mac, Self.gemma), Self.ref(Self.mac, .apple)])
        #expect(l.hidden == [Self.ref(Self.mac, Self.qwen)])
        // Detection reporting the row again never brings it back.
        #expect(!order(l).contains(Self.ref(Self.mac, Self.qwen)))
    }

    @Test func addWithANewerStampBeatsAnOlderRemoval() {
        let rows = [Self.row(.apple), Self.row(Self.qwen)]
        let removed = SharedChoices(marks: [Self.s(Self.mac, Self.qwen): .init(rev: 4, by: Self.phone, gone: true)])
        let added = SharedChoices(marks: [Self.s(Self.mac, Self.qwen): .init(rev: 5, by: Self.mac, gone: false)])
        var l = Self.effective([Self.device(Self.mac, .mac, rows: rows, choices: added),
                                Self.device(Self.phone, .iPhone, rows: [], choices: removed)])
        #expect(order(l).contains(Self.ref(Self.mac, Self.qwen)) && l.hidden.isEmpty)
        // An older Add loses to a newer removal.
        let older = SharedChoices(marks: [Self.s(Self.mac, Self.qwen): .init(rev: 3, by: Self.mac, gone: false)])
        l = Self.effective([Self.device(Self.mac, .mac, rows: rows, choices: older),
                            Self.device(Self.phone, .iPhone, rows: [], choices: removed)])
        #expect(!order(l).contains(Self.ref(Self.mac, Self.qwen)))
    }

    // MARK: Reported rows

    @Test func unlistedRowsAreAppendedByFirstReported() {
        // Nothing is listed. The iPhone's row was first reported before the Mac's: although Macs come first on a tie,
        // the new Mac models land below the older iPhone row.
        let phoneRows = [Self.row(.apple, f: Self.t0)]
        let macRows = [Self.row(.apple, f: Self.t0.addingTimeInterval(600)), Self.row(Self.qwen, f: Self.t0.addingTimeInterval(1200))]
        let l = Self.effective([Self.device(Self.mac, .mac, rows: macRows),
                                Self.device(Self.phone, .iPhone, rows: phoneRows)])
        #expect(order(l) == [Self.ref(Self.phone, .apple), Self.ref(Self.mac, .apple), Self.ref(Self.mac, Self.qwen)])
        #expect(l.rows.map(\.explicit) == [false, false, false])
        // A listed row keeps its place above every unlisted one, however late it was first reported.
        let copy = SharedChoices(list: Self.list(Self.phone, rev: 1, [Self.ref(Self.mac, Self.qwen)]))
        let listed = Self.effective([Self.device(Self.mac, .mac, rows: macRows, choices: copy),
                                     Self.device(Self.phone, .iPhone, rows: phoneRows)])
        #expect(order(listed) == [Self.ref(Self.mac, Self.qwen), Self.ref(Self.phone, .apple), Self.ref(Self.mac, .apple)])
        // Same first-reported time: Macs first. A time in the future (a clock ahead) counts as now.
        let same = Self.effective([Self.device(Self.phone, .iPhone, rows: [Self.row(.apple, f: Self.t0)]),
                                   Self.device(Self.mac, .mac, rows: [Self.row(.apple, f: Self.t0)]),
                                   Self.device(Self.mac2, .mac, rows: [Self.row(.apple, f: Self.now.addingTimeInterval(86_400))])])
        #expect(order(same) == [Self.ref(Self.mac, .apple), Self.ref(Self.phone, .apple), Self.ref(Self.mac2, .apple)])
    }

    /// Models found in one look are first reported in the same second: they land in the order the device reports
    /// them, which is the order it found them, not in the order of their names; the first list (the seed) keeps it.
    @Test func rowsFirstReportedTogetherKeepTheOrderTheyWereFound() {
        let lms = ModelKey.local(.lmstudio, "qwen/qwen3-8b")
        let rows = [Self.row(.apple), Self.row(Self.qwen), Self.row(Self.gemma), Self.row(lms)]
        let l = Self.effective([Self.device(Self.mac, .mac, rows: rows)])
        #expect(order(l) == [Self.ref(Self.mac, .apple), Self.ref(Self.mac, Self.qwen), Self.ref(Self.mac, Self.gemma),
                             Self.ref(Self.mac, lms)])
        let seed = ModelList.seed(selfID: Self.mac, devices: [Self.device(Self.mac, .mac, rows: rows)])
        #expect(seed.rows == [Self.s(Self.mac, .apple), Self.s(Self.mac, Self.qwen), Self.s(Self.mac, Self.gemma),
                              Self.s(Self.mac, lms)])
        // Apple's row still comes first in the seed, wherever the report has it.
        let appleLast = [Self.row(Self.gemma), Self.row(Self.qwen), Self.row(.apple)]
        #expect(ModelList.seed(selfID: Self.mac, devices: [Self.device(Self.mac, .mac, rows: appleLast)]).rows
                == [Self.s(Self.mac, .apple), Self.s(Self.mac, Self.gemma), Self.s(Self.mac, Self.qwen)])
    }

    @Test func aListedRowNotReportedStaysWithNoStatus() {
        let copy = SharedChoices(list: Self.list(Self.mac, rev: 2, [Self.ref(Self.mac, Self.gemma), Self.ref(Self.mac, .apple)]))
        let l = Self.effective([Self.device(Self.mac, .mac, rows: [Self.row(.apple)], choices: copy)])
        #expect(order(l) == [Self.ref(Self.mac, Self.gemma), Self.ref(Self.mac, .apple)])
        #expect(l.rows[0].status == nil && !l.rows[0].reported && l.rows[0].displayModel == "gemma3:12b")
        #expect(l.rows[1].status == .ready && l.rows[1].reported && l.rows[1].isThisDevice)
        #expect(l.rows[1].identity == .init(provider: "apple", model: "apple.core3"))
        // A listed row whose device is not counted is left out.
        let gone = SharedChoices(list: Self.list(Self.mac, rev: 2, [Self.ref(Self.mac2, .apple), Self.ref(Self.mac, .apple)]))
        #expect(order(Self.effective([Self.device(Self.mac, .mac, rows: [Self.row(.apple)], choices: gone)])) == [Self.ref(Self.mac, .apple)])
    }

    @Test func aV9DeviceGivesOneDerivedAppleRow() {
        func v9(_ state: SummarizerState?, _ model: String? = "apple.core3") -> DeviceSnapshot {
            DeviceSnapshot(id: Self.mac2, platform: .mac, createdAt: Self.t0, activeAt: Self.now, legacySummarizer: state,
                           legacyModel: model)
        }
        let cases: [(SummarizerState, RowStatus, Bool)] = [(.ready, .ready, true), (.off, .ready, false),
                                                          (.preparing, .preparing, true), (.appleIntelligenceOff, .aiOff, true)]
        for (state, status, auto) in cases {
            let l = Self.effective([Self.device(Self.mac, .mac, rows: []), v9(state)])
            #expect(l.rows.count == 1, "\(state)")
            #expect(l.rows.first?.ref == Self.ref(Self.mac2, .apple) && l.rows.first?.status == status, "\(state)")
            #expect(l.rows.first?.device.auto == auto && l.rows.first?.firstReported == Self.t0, "\(state)")
            #expect(l.rows.first?.identity == .init(provider: "apple", model: "apple.core3"), "\(state)")
        }
        // No row: unsupported, an unknown state, or a model that is not Apple's (a V9 build on the M1 local server).
        for d in [v9(.unsupported), v9(nil), v9(.ready, "qwen3:14b"), v9(.ready, nil)] {
            #expect(Self.effective([Self.device(Self.mac, .mac, rows: []), d]).rows.isEmpty)
        }
    }

    @Test func anUnknownKeyIsKeptInPlace() {
        let future = ModelKey("wasm|chip|tiny")
        let copy = SharedChoices(list: Self.list(Self.mac, rev: 2, [Self.ref(Self.mac2, future), Self.ref(Self.mac, .apple)]))
        let l = Self.effective([Self.device(Self.mac, .mac, rows: [Self.row(.apple)], choices: copy),
                                Self.device(Self.mac2, .mac, rows: [DeviceReport.Row(k: future.raw, s: "r", f: 1)])])
        #expect(order(l) == [Self.ref(Self.mac2, future), Self.ref(Self.mac, .apple)])
        #expect(!l.rows[0].ref.key.isChoosable && l.rows[0].displayModel == "wasm|chip|tiny")
        // An edit keeps it where it is.
        guard case .success(let c) = ModelList.edit(l, .moveDown(Self.ref(Self.mac, .apple)), selfID: Self.mac, now: Self.now)
        else { Issue.record("refused"); return }
        #expect(c.list?.rows == [Self.s(Self.mac2, future), Self.s(Self.mac, .apple)])
    }

    // MARK: Sync off (D7)

    @Test func syncOffShowsOnlyThisDevicesRowsAndOwnCopy() {
        let own = SharedChoices(list: Self.list(Self.mac, rev: 2, [Self.ref(Self.phone, .apple), Self.ref(Self.mac, Self.qwen),
                                                                  Self.ref(Self.mac, .apple)]),
                                prompt: .init(rev: 2, by: Self.mac, text: "Mine"))
        let newer = SharedChoices(list: Self.list(Self.phone, rev: 9, [Self.ref(Self.mac, .apple)]),
                                  prompt: .init(rev: 9, by: Self.phone, text: "Phone's"))
        let devices = [Self.device(Self.mac, .mac, rows: [Self.row(.apple), Self.row(Self.qwen)], choices: own),
                       Self.device(Self.phone, .iPhone, rows: [Self.row(.apple)], choices: newer)]
        let l = Self.effective(devices, syncOn: false)
        #expect(order(l) == [Self.ref(Self.mac, Self.qwen), Self.ref(Self.mac, .apple)])
        #expect(l.promptText == "Mine" && l.maxRev == 2 && l.devices.map(\.id) == [Self.mac])
    }

    @Test func aMoveWhileFilteredKeepsTheOtherDevicesPositions() throws {
        let own = SharedChoices(list: Self.list(Self.mac, rev: 2, [Self.ref(Self.phone, .apple), Self.ref(Self.mac, Self.qwen),
                                                                  Self.ref(Self.phone, Self.gemma), Self.ref(Self.mac, .apple)]))
        let devices = [Self.device(Self.mac, .mac, rows: [Self.row(.apple), Self.row(Self.qwen)], choices: own),
                       Self.device(Self.phone, .iPhone, rows: [Self.row(.apple)])]
        let l = Self.effective(devices, syncOn: false)
        let c = try ModelList.edit(l, .moveToTop(Self.ref(Self.mac, .apple)), selfID: Self.mac, now: Self.now).get()
        #expect(c.list?.rows == [Self.s(Self.phone, .apple), Self.s(Self.mac, .apple), Self.s(Self.phone, Self.gemma),
                                 Self.s(Self.mac, Self.qwen)])
        #expect(c.list?.rev == 3 && c.list?.by == Self.mac)
    }

    /// The iPhone's drag (`.move`): one write puts the row at its new place among the visible rows, and with sync off
    /// the other devices' rows keep theirs (D7), as the menu's moves do.
    @Test func aDragMovesTheRowToItsPlaceInOneEdit() throws {
        let own = SharedChoices(list: Self.list(Self.mac, rev: 2, [Self.ref(Self.mac, .apple), Self.ref(Self.phone, .apple),
                                                                  Self.ref(Self.mac, Self.qwen), Self.ref(Self.mac, Self.gemma)]))
        let devices = [Self.device(Self.mac, .mac, rows: [Self.row(.apple), Self.row(Self.qwen), Self.row(Self.gemma)],
                                   choices: own),
                       Self.device(Self.phone, .iPhone, rows: [Self.row(.apple)])]
        let l = Self.effective(devices)
        let down = try ModelList.edit(l, .move(Self.ref(Self.mac, .apple), to: 2), selfID: Self.mac, now: Self.now).get()
        #expect(down.list?.rows == [Self.s(Self.phone, .apple), Self.s(Self.mac, Self.qwen), Self.s(Self.mac, .apple),
                                    Self.s(Self.mac, Self.gemma)])
        #expect(down.list?.rev == 3 && down.list?.by == Self.mac)
        let past = try ModelList.edit(l, .move(Self.ref(Self.mac, .apple), to: 99), selfID: Self.mac, now: Self.now).get()
        #expect(past.list?.rows.last == Self.s(Self.mac, .apple), "clamped to the bottom")
        let filtered = Self.effective(devices, syncOn: false)
        let up = try ModelList.edit(filtered, .move(Self.ref(Self.mac, Self.gemma), to: 0), selfID: Self.mac, now: Self.now)
            .get()
        #expect(up.list?.rows == [Self.s(Self.mac, Self.gemma), Self.s(Self.phone, .apple), Self.s(Self.mac, .apple),
                                  Self.s(Self.mac, Self.qwen)])
    }

    // MARK: Edits

    @Test func editsStampOnlyThePartTheyChange() throws {
        let copy = SharedChoices(list: Self.list(Self.phone, rev: 4, [Self.ref(Self.mac, .apple), Self.ref(Self.mac, Self.qwen)], wait: 5),
                                 marks: [Self.s(Self.mac, Self.gemma): .init(rev: 6, by: Self.phone, gone: true)],
                                 prompt: .init(rev: 2, by: Self.phone, text: "P"))
        let devices = [Self.device(Self.mac, .mac, rows: [Self.row(.apple), Self.row(Self.qwen), Self.row(Self.gemma)]),
                       Self.device(Self.phone, .iPhone, rows: [], choices: copy)]
        let l = Self.effective(devices)
        let up = try ModelList.edit(l, .moveUp(Self.ref(Self.mac, Self.qwen)), selfID: Self.mac, now: Self.now).get()
        #expect(up.list == Self.list(Self.mac, rev: 7, [Self.ref(Self.mac, Self.qwen), Self.ref(Self.mac, .apple)], wait: 5))
        #expect(up.prompt == copy.prompt && up.marks == copy.marks)
        let wait = try ModelList.edit(l, .setWait(5000), selfID: Self.mac, now: Self.now).get()
        #expect(wait.list?.waitMin == 1440 && wait.list?.rev == 7 && wait.list?.rows == copy.list?.rows)
        let prompt = try ModelList.edit(l, .setPrompt("New"), selfID: Self.mac, now: Self.now).get()
        #expect(prompt.prompt == .init(rev: 7, by: Self.mac, text: "New") && prompt.list == copy.list)
        let removed = try ModelList.edit(l, .remove(Self.ref(Self.mac, .apple)), selfID: Self.mac, now: Self.now).get()
        #expect(removed.marks[Self.s(Self.mac, .apple)] == .init(rev: 7, by: Self.mac, gone: true))
        #expect(removed.list?.rows == [Self.s(Self.mac, Self.qwen)])
        // Add brings a removed row back at the bottom.
        let added = try ModelList.edit(l, .add(Self.ref(Self.mac, Self.gemma)), selfID: Self.mac, now: Self.now).get()
        #expect(added.marks[Self.s(Self.mac, Self.gemma)] == .init(rev: 7, by: Self.mac, gone: false))
        #expect(added.list?.rows == [Self.s(Self.mac, .apple), Self.s(Self.mac, Self.qwen), Self.s(Self.mac, Self.gemma)])
        let after = Self.effective([devices[0], Self.device(Self.phone, .iPhone, rows: [], choices: added)])
        #expect(order(after).last == Self.ref(Self.mac, Self.gemma))
    }

    /// A Claude model is one place for all devices (Liam, 2026-12-18; `ModelList.groupKey`): its rows, even apart in a
    /// list an older build wrote, are one place where the first one is; every move takes them together, Remove takes
    /// them all, and a device's new row of it joins the group.
    @Test func aClaudeModelsRowsAreOnePlaceForEveryEdit() throws {
        let opus = ClaudeModels.key("claude-opus-5-5")
        let order = [Self.ref(Self.mac, .apple), Self.ref(Self.mac, opus), Self.ref(Self.phone, .apple),
                     Self.ref(Self.phone, opus), Self.ref(Self.mac, Self.qwen)]
        let devices = [Self.device(Self.mac, .mac, rows: [Self.row(.apple), Self.row(Self.qwen)],
                                   choices: .init(list: Self.list(Self.mac, rev: 2, order))),
                       Self.device(Self.phone, .iPhone, rows: [Self.row(.apple)]),
                       Self.device(Self.mac2, .mac, rows: [])]
        let l = Self.effective(devices)
        #expect(ModelList.places(l.rows.map(\.ref)) == [[Self.ref(Self.mac, .apple)],
                                                         [Self.ref(Self.mac, opus), Self.ref(Self.phone, opus)],
                                                         [Self.ref(Self.phone, .apple)], [Self.ref(Self.mac, Self.qwen)]])
        func rows(_ op: ModelList.Edit) throws -> [String]? {
            try ModelList.edit(l, op, selfID: Self.mac, now: Self.now).get().list?.rows
        }
        #expect(try rows(.moveToTop(Self.ref(Self.phone, opus))) == [
            Self.s(Self.mac, opus), Self.s(Self.phone, opus), Self.s(Self.mac, .apple), Self.s(Self.phone, .apple),
            Self.s(Self.mac, Self.qwen)])
        #expect(try rows(.moveDown(Self.ref(Self.mac, opus))) == [
            Self.s(Self.mac, .apple), Self.s(Self.phone, .apple), Self.s(Self.mac, opus), Self.s(Self.phone, opus),
            Self.s(Self.mac, Self.qwen)])
        // The drag's place counts the group once.
        #expect(try rows(.move(Self.ref(Self.mac, .apple), to: 1)) == [
            Self.s(Self.mac, opus), Self.s(Self.phone, opus), Self.s(Self.mac, .apple), Self.s(Self.phone, .apple),
            Self.s(Self.mac, Self.qwen)])
        // Moving another row past the group keeps it together.
        #expect(try rows(.moveUp(Self.ref(Self.phone, .apple))) == [
            Self.s(Self.mac, .apple), Self.s(Self.phone, .apple), Self.s(Self.mac, opus), Self.s(Self.phone, opus),
            Self.s(Self.mac, Self.qwen)])
        let removed = try ModelList.edit(l, .remove(Self.ref(Self.mac, opus)), selfID: Self.mac, now: Self.now).get()
        #expect(removed.list?.rows == [Self.s(Self.mac, .apple), Self.s(Self.phone, .apple), Self.s(Self.mac, Self.qwen)])
        #expect(removed.marks[Self.s(Self.mac, opus)]?.gone == true && removed.marks[Self.s(Self.phone, opus)]?.gone == true)
        #expect(try rows(.add(Self.ref(Self.mac2, opus))) == [
            Self.s(Self.mac, .apple), Self.s(Self.mac, opus), Self.s(Self.phone, .apple), Self.s(Self.phone, opus),
            Self.s(Self.mac2, opus), Self.s(Self.mac, Self.qwen)])
        // A model with no row yet still goes to the bottom.
        let sonnet = ClaudeModels.key("claude-sonnet-5-5")
        #expect(try rows(.add(Self.ref(Self.mac, sonnet)))?.last == Self.s(Self.mac, sonnet))
    }

    /// A winning prompt over this build's limits (a later build's longer instructions) is received as it is and used
    /// cleaned, but it never blocks an edit of the list: it is left out of this device's copy (never cut, never
    /// restamped), and every edit is saved.
    @Test func aReceivedPromptOverTheLimitsNeverBlocksAnEdit() throws {
        let long = String(repeating: "Keep it short. ", count: 80)   // 1,200 characters
        let copy = SharedChoices(list: Self.list(Self.phone, rev: 4, [Self.ref(Self.mac, .apple), Self.ref(Self.mac, Self.qwen)]),
                                 prompt: .init(rev: 5, by: Self.phone, text: long))
        let devices = [Self.device(Self.mac, .mac, rows: [Self.row(.apple), Self.row(Self.qwen)]),
                       Self.device(Self.phone, .iPhone, rows: [], choices: copy)]
        let l = Self.effective(devices)
        #expect(l.promptText == long, "received as it is")
        #expect(SummaryPrompts.customGuidance(l.promptText)?.count == 1_000, "used cleaned")
        for op: ModelList.Edit in [.moveUp(Self.ref(Self.mac, Self.qwen)), .remove(Self.ref(Self.mac, Self.qwen)),
                                   .add(Self.ref(Self.mac, Self.gemma)), .setWait(10)] {
            let edited = try ModelList.edit(l, op, selfID: Self.mac, now: Self.now).get()
            #expect(edited.prompt == nil, "\(op): left out of this device's copy")
            #expect(ModelRowCodec.encode(edited) != nil, "\(op): the copy can be written")
            // The other device's copy still holds the text, so the list keeps it.
            let after = Self.effective([devices[0], devices[1], Self.device(Self.mac2, .mac, rows: [], choices: edited)])
            #expect(after.promptText == long)
        }
        // A new text of the user's own replaces it, within the limits.
        let set = try ModelList.edit(l, .setPrompt("Lead with the decisions."), selfID: Self.mac, now: Self.now).get()
        #expect(set.prompt == .init(rev: 6, by: Self.mac, text: "Lead with the decisions."))
    }

    // MARK: Seed

    @Test func theSeedPutsMacsFirst() {
        let devices = [Self.device(Self.phone, .iPhone, rows: [Self.row(.apple)], createdAt: Self.t0),
                       Self.device(Self.mac2, .mac, rows: [Self.row(Self.qwen), Self.row(.apple, f: Self.now)],
                                   createdAt: Self.t0.addingTimeInterval(60)),
                       Self.device(Self.mac, .mac, rows: [Self.row(.apple)], createdAt: Self.t0.addingTimeInterval(30))]
        let seed = ModelList.seed(selfID: Self.mac, devices: devices)
        #expect(seed.rev == 1 && seed.by == Self.mac && seed.waitMin == 0)
        #expect(seed.rows == [Self.s(Self.mac, .apple), Self.s(Self.mac2, .apple), Self.s(Self.mac2, Self.qwen),
                              Self.s(Self.phone, .apple)])
    }

    // MARK: Adoption

    @Test func adoptionCopiesTheWinnersWithTheirStamps() {
        let winners = SharedChoices(list: Self.list(Self.phone, rev: 8, [Self.ref(Self.mac, .apple)]),
                                    marks: [Self.s(Self.mac, Self.qwen): .init(rev: 8, by: Self.phone, gone: true)],
                                    prompt: .init(rev: 3, by: Self.phone, text: "P"))
        let own = SharedChoices(list: Self.list(Self.mac, rev: 2, []),
                                marks: [Self.s(Self.mac, Self.gemma): .init(rev: 2, by: Self.mac, gone: true)],
                                prompt: .init(rev: 5, by: Self.mac, text: "Mine"))
        let l = Self.effective([Self.device(Self.mac, .mac, rows: [Self.row(.apple)], choices: own),
                                Self.device(Self.phone, .iPhone, rows: [], choices: winners)])
        let merged = ModelList.merged(own: own, winners: l)
        #expect(merged.list == winners.list && merged.prompt == own.prompt)
        #expect(merged.marks.count == 2 && merged.marks[Self.s(Self.mac, Self.qwen)]?.rev == 8)
        // Merging again changes nothing.
        #expect(ModelList.merged(own: merged, winners: l) == merged)
    }

    // MARK: Limits (D28)

    static func longKey(_ i: Int) -> ModelKey { .local(.lmstudio, String(format: "m%03d-", i) + String(repeating: "x", count: 110)) }

    @Test func overTheCapsMarksOfUncountedDevicesGoFirstAndOtherwiseTheEditIsRefused() throws {
        let gone = UUID(uuidString: "D0000000-0000-4000-8000-000000000004")!
        // 128 marks: 10 of a device that is not counted (the oldest stamps are the counted Mac's), 118 of the Mac's
        // rows, which it still reports.
        var marks: [String: SharedChoices.Mark] = [:]
        for i in 0..<10 { marks[Self.s(gone, Self.longKey(i))] = .init(rev: Int64(100 + i), by: Self.phone, gone: true) }
        for i in 10..<128 { marks[Self.s(Self.mac, Self.longKey(i))] = .init(rev: Int64(i - 10 + 1), by: Self.phone, gone: true) }
        let macRows = (10..<128).prefix(32).map { Self.row(Self.longKey($0)) }
        let copy = SharedChoices(list: Self.list(Self.phone, rev: 200, []), marks: marks)
        let devices = [Self.device(Self.mac, .mac, rows: [Self.row(.apple)] + macRows.prefix(31), choices: nil),
                       Self.device(Self.phone, .iPhone, rows: [], choices: copy)]
        let l = Self.effective(devices)
        #expect(l.marks.count == 128)

        // One more mark: the oldest mark of the uncounted device goes, never a counted one's.
        let removal = try ModelList.edit(l, .remove(Self.ref(Self.mac, .apple)), selfID: Self.mac, now: Self.now).get()
        #expect(removal.marks.count == 128)
        #expect(removal.marks[Self.s(gone, Self.longKey(0))] == nil)
        #expect((1..<10).allSatisfy { removal.marks[Self.s(gone, Self.longKey($0))] != nil })
        #expect(removal.marks[Self.s(Self.mac, Self.longKey(10))]?.rev == 1)   // the oldest overall, but counted

        // A counted device last seen over 30 days ago gives up marks of rows it no longer reports, never of a row it
        // still reports.
        var stale = devices
        stale[0].activeAt = Self.now.addingTimeInterval(-31 * 86_400)
        var onlyCounted = marks.filter { !$0.key.hasPrefix(gone.uuidString) }
        for i in 128..<138 { onlyCounted[Self.s(Self.mac, Self.longKey(i))] = .init(rev: 50, by: Self.phone, gone: true) }
        stale[1].choices = SharedChoices(list: Self.list(Self.phone, rev: 200, []), marks: onlyCounted)
        let staleList = Self.effective(stale)
        let trimmed = try ModelList.edit(staleList, .remove(Self.ref(Self.mac, .apple)), selfID: Self.mac, now: Self.now).get()
        #expect(trimmed.marks.count == 128)
        for r in macRows.prefix(31) { #expect(trimmed.marks[Self.ref(Self.mac, r.key).string] != nil) }

        // Every mark is of a counted, fresh device: the edit is refused, nothing is cut.
        var freshMarks = marks.filter { !$0.key.hasPrefix(gone.uuidString) }
        for i in 200..<210 { freshMarks[Self.s(Self.mac, Self.longKey(i))] = .init(rev: 1, by: Self.phone, gone: true) }
        let freshCopy = SharedChoices(list: Self.list(Self.phone, rev: 200, []), marks: freshMarks)
        let fresh = Self.effective([Self.device(Self.mac, .mac, rows: [Self.row(.apple)]),
                                    Self.device(Self.phone, .iPhone, rows: [], choices: freshCopy)])
        #expect(fresh.marks.count == 128)
        #expect(ModelList.edit(fresh, .remove(Self.ref(Self.mac, .apple)), selfID: Self.mac, now: Self.now) == .failure(ListFull()))
    }
}

/// The store side of the list (§4 "Counting devices"): which rows count, and this device's own copy under D29.
@Suite("Model list: counted devices")
@MainActor
struct ModelDevicesTests {
    static let account = String(repeating: "a1", count: 32)

    @MainActor struct Harness {
        let root: URL
        let container: ModelContainer
        let store: LibraryStore
        var context: ModelContext { container.mainContext }
        var selfID: UUID { store.deviceRecordID! }

        @MainActor init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("modeldevices-\(UUID().uuidString)", isDirectory: true)
            container = try ModelContainerFactory.make(inMemory: true, url: nil)
            store = LibraryStore(context: container.mainContext, paths: AppPaths(root: root), deviceIdentity: FixedDeviceIdentity("mac"),
                                 clock: .frozen(Seeds.Dates.d), localChannel: CaptureChannel.mac)
        }

        @MainActor @discardableResult
        func device(_ id: UUID, kind: String = CaptureChannel.mac, choices: SharedChoices?, account: String? = nil,
                    synced: Bool) throws -> LibraryDevice {
            let d = LibraryDevice(id: id, kind: kind, appVersion: "0.6.0", summarizerRaw: "ready", now: Seeds.Dates.a)
            context.insert(d)
            d.modelsData = ModelRowCodec.encode(DeviceReport(auto: true, rows: [.init(k: "apple", s: "r", f: 1)]))
            d.choicesData = choices.flatMap(ModelRowCodec.encode)
            d.choicesAccount = account
            if synced {
                let state = SyncRecordState(recordName: SyncRecordID(type: .device, entityID: id).recordName, type: .device,
                                            entityID: id, now: Seeds.Dates.a)
                state.systemFields = Data([1])
                context.insert(state)
            }
            try context.save()
            return d
        }
    }

    static let copy = SharedChoices(prompt: .init(rev: 1, by: UUID(), text: "P"))

    @Test func uncountedDevicesAndAnotherAccountsOwnCopyAreLeftOut() throws {
        let h = try Harness()
        defer { try? FileManager.default.removeItem(at: h.root) }
        let synced = UUID(), unsynced = UUID(), watch = UUID()
        try h.device(h.selfID, choices: Self.copy, account: String(repeating: "b2", count: 32), synced: false)
        try h.device(synced, kind: CaptureChannel.iphone, choices: Self.copy, synced: true)
        try h.device(unsynced, choices: Self.copy, synced: false)
        try h.device(watch, kind: "watch", choices: nil, synced: true)

        // Sync on: this device and the rows whose record came from the zone; a kind this build does not know is left
        // out. This device's copy belongs to another account, so it does not count (D29).
        let on = try h.store.modelDevices(syncOn: true, accountHash: Self.account)
        #expect(Set(on.map(\.id)) == [h.selfID, synced])
        #expect(on.first { $0.id == h.selfID }?.choices == nil)
        #expect(on.first { $0.id == synced }?.choices == Self.copy && on.first { $0.id == synced }?.platform == .iPhone)
        #expect(on.first { $0.id == h.selfID }?.report?.rows.first?.k == "apple")
        // Once it belongs to the account, it counts.
        try #require(try h.store.deviceRow(h.selfID)).choicesAccount = Self.account
        #expect(try h.store.modelDevices(syncOn: true, accountHash: Self.account).first { $0.id == h.selfID }?.choices == Self.copy)
        // No account on either side never counts.
        #expect(try h.store.modelDevices(syncOn: true, accountHash: nil).first { $0.id == h.selfID }?.choices == nil)

        // Sync off: every stored row (the list then keeps this device alone), and this device's copy whatever its
        // account.
        try #require(try h.store.deviceRow(h.selfID)).choicesAccount = nil
        let off = try h.store.modelDevices(syncOn: false, accountHash: nil)
        #expect(Set(off.map(\.id)) == [h.selfID, synced, unsynced])
        #expect(off.first { $0.id == h.selfID }?.choices == Self.copy)
        #expect(try h.store.countedDeviceRows(syncOn: false).count == 4)
    }
}
