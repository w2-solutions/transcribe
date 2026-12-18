import Foundation
import Observation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// What Settings → Summaries shows of the model list (`model-providers.md` §8, `ModelListPresentation`): the rows'
/// titles, subtitles and statuses (the "Row statuses" table), which menu items can be chosen, the Add Model menu, the
/// notes, the wait field's parsing and the instructions editor's Save. Then the same through `ModelRanking` over the
/// fake source and opener, and the fake run's data (`modelsAcrossDevices`, `modelsSyncOff`).
@Suite("Model list: what Settings shows")
@MainActor
struct ModelListPresentationTests {
    nonisolated static let mac = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!
    nonisolated static let mbp = UUID(uuidString: "00000000-0000-4000-8000-0000000000B2")!
    nonisolated static let phone = UUID(uuidString: "00000000-0000-4000-8000-0000000000C3")!
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let t0 = now.addingTimeInterval(-10 * 86_400)
    nonisolated static let qwen = ModelKey.local(.ollama, "qwen3:14b")
    nonisolated static let gemma = ModelKey.local(.ollama, "gemma3:12b")
    nonisolated static let lms = ModelKey.local(.lmstudio, "qwen/qwen3-8b")
    nonisolated static let mlx = ModelKey.local(.mlx, "mlx-community/Qwen3-8B-4bit")
    static let en = Locale(identifier: "en_AU")

    static func row(_ k: ModelKey, _ s: RowStatus = .ready, rs: Date? = nil, raw: String? = nil) -> DeviceReport.Row {
        DeviceReport.Row(k: k.raw, s: raw ?? s.rawValue, f: Int64(t0.timeIntervalSince1970),
                         rs: rs.map { Int64($0.timeIntervalSince1970) }, p: k == .apple ? "apple" : "localServer",
                         m: k.model ?? "apple.core3")
    }

    static func device(_ id: UUID, _ platform: DevicePlatform, _ rows: [DeviceReport.Row], auto: Bool = true,
                       away: Bool = false, activeAt: Date = now, choices: SharedChoices? = nil) -> DeviceSnapshot {
        DeviceSnapshot(id: id, platform: platform, createdAt: t0, activeAt: activeAt,
                       report: DeviceReport(auto: auto, away: away, rows: rows), choices: choices)
    }

    static func inputs(_ devices: [DeviceSnapshot], syncOn: Bool = true, canEdit: Bool = true,
                       platform: DevicePlatform = .mac) -> ModelListPresentation.Inputs {
        let list = ModelList.effective(selfID: mac, devices: devices, syncOn: syncOn, now: now)
        let labels = ModelRanking.labels(devices: list.devices, selfID: mac, selfPlatform: platform)
        var i = ModelListPresentation.Inputs(list: list, selfID: mac, platform: platform, labels: labels, syncOn: syncOn,
                                             canEdit: canEdit, now: now)
        i.locale = en
        return i
    }

    // MARK: Rows

    @Test func rowsHaveTheirPlaceModelDeviceAndStatus() {
        var mbpReport = Self.device(Self.mbp, .mac, [Self.row(Self.qwen)], activeAt: Self.now.addingTimeInterval(-120))
        mbpReport.report?.name = "MacBook Pro"
        let p = ModelListPresentation.make(Self.inputs([
            Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(Self.lms, .notRunning)]),
            mbpReport,
            Self.device(Self.phone, .iPhone, [Self.row(.apple, .aiOff)], activeAt: Self.now.addingTimeInterval(-3 * 3600)),
        ]))
        #expect(p.rows.map(\.title) == ["1. Apple’s model", "2. qwen/qwen3-8b", "3. qwen3:14b", "4. Apple’s model"])
        #expect(p.rows.map(\.rank) == [1, 2, 3, 4])
        #expect(p.rows.map(\.model) == ["Apple’s model", "qwen/qwen3-8b", "qwen3:14b", "Apple’s model"])
        #expect(p.canReorder)
        #expect(p.rows.map(\.subtitle) == [
            "on this Mac · Ready",
            "on this Mac · Server not running",
            "on MacBook Pro · Ready · seen 2 minutes ago",
            "on your iPhone · Apple Intelligence is off",
        ])
        #expect(p.rows.map(\.index) == [0, 1, 2, 3])
        #expect(p.rows.map(\.isThisDevice) == [true, true, false, false])
        #expect(p.order == "apple on this Mac; local|lmstudio|qwen/qwen3-8b on this Mac; local|ollama|qwen3:14b on MacBook Pro; apple on your iPhone")
        #expect(p.firstReady == "Apple’s model on this Mac")
        #expect(!p.appleOnly)
    }

    // MARK: Providers (Settings → Models, 2026-12-18)

    /// Apple Intelligence takes this device's Apple row's status; Anthropic shows only where the build has Claude, with
    /// the key's state and how many Claude models are listed; the Mac adds its model servers.
    @Test func providersFollowTheListAndTheKey() {
        let opus = ModelKey.hosted(company: ClaudeModels.company, model: "claude-opus-5-5")
        var i = Self.inputs([Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(Self.qwen), Self.row(opus)])])
        var p = ModelListPresentation.make(i)
        #expect(p.providers.map(\.kind) == [.apple, .servers], "no Anthropic row without Claude in the build")
        #expect(p.providers.map(\.title) == ["Apple Intelligence", "Model servers on this Mac"])
        #expect(p.providers[0].status == "Ready")
        #expect(p.providers[1].status == "1 model in your list")

        i.claudeKey = .valid
        i.claudeKeyHint = "…7Qx"
        p = ModelListPresentation.make(i)
        #expect(p.providers.map(\.kind) == [.apple, .anthropic, .servers])
        #expect(p.providers[1].title == "Anthropic (Claude)")
        #expect(p.providers[1].status == "Added · …7Qx · 1 model in your list")
        #expect(!p.providers[1].isProblem)

        i.claudeKey = .rejected
        p = ModelListPresentation.make(i)
        #expect(p.providers[1].status == "Key not accepted · 1 model in your list" && p.providers[1].isProblem)
        i.claudeKey = HostedKeyState.none
        p = ModelListPresentation.make(i)
        #expect(p.providers[1].status == "Not added" && !p.providers[1].isProblem)
    }

    /// A Claude model is one row "on all your devices" (Liam, 2026-12-18), however many devices list it, in the place
    /// of its first row and with this device's status; its menus act on this device's row. A removed Claude model is
    /// offered again from the Claude section, not as a removed row per device, and a model listed on any device is
    /// not offered.
    @Test func aClaudeModelIsOneRowForAllDevices() {
        let opus = ClaudeModels.key("claude-opus-5-5")
        let sonnet = ClaudeModels.key("claude-sonnet-5-5")
        let order = [RowRef(device: Self.mac, key: .apple), RowRef(device: Self.phone, key: opus),
                     RowRef(device: Self.mac, key: opus), RowRef(device: Self.phone, key: .apple)]
        let copy = SharedChoices(list: .init(rev: 2, by: Self.mac, rows: order.map(\.string), waitMin: 0),
                                 marks: [RowRef(device: Self.phone, key: sonnet).string: .init(rev: 2, by: Self.mac, gone: true)])
        var i = Self.inputs([
            Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(opus, .unavailable)], choices: copy),
            Self.device(Self.phone, .iPhone, [Self.row(.apple), Self.row(opus), Self.row(sonnet)]),
        ])
        i.ownReasons[opus] = .keyRejected
        i.claudeKey = .rejected
        i.claudeOffered = [HostedModelOption(model: "claude-opus-5-5"), HostedModelOption(model: "claude-sonnet-5-5")]
        let p = ModelListPresentation.make(i)
        #expect(p.rows.map(\.title) == ["1. Apple’s model", "2. Claude Opus 5.5", "3. Apple’s model"])
        #expect(p.rows[1].subtitle == "on all your devices · \(SummaryCopy.claudeKeyRejectedShort)")
        #expect(p.rows[1].ref == RowRef(device: Self.mac, key: opus) && p.rows[1].isThisDevice)
        #expect(p.rows[1].members == [RowRef(device: Self.phone, key: opus), RowRef(device: Self.mac, key: opus)])
        #expect(p.rows.map(\.canMoveDown) == [true, true, false])
        #expect(p.order.contains("hosted|anthropic|claude-opus-5-5 on all your devices"))
        #expect(p.removed.isEmpty, "\(p.removed)")
        #expect(p.claude.map(\.id) == ["claude|claude-sonnet-5-5"])
        #expect(p.providers.first { $0.kind == .anthropic }?.status.hasSuffix("1 model in your list") == true)

        // With sync off only this device's row shows, named for this Mac.
        let off = ModelListPresentation.make(Self.inputs([
            Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(opus)], choices: copy),
            Self.device(Self.phone, .iPhone, [Self.row(.apple), Self.row(opus)]),
        ], syncOn: false))
        #expect(off.rows.map(\.subtitle) == ["on this Mac · Ready", "on this Mac · Ready"])
    }

    /// The iPhone has no servers row; its Apple row says why when Apple's model can't run or isn't listed.
    @Test func theIPhonesProvidersSayWhyAppleIsMissing() {
        var i = Self.inputs([Self.device(Self.mac, .iPhone, [])], platform: .iPhone)
        i.appleIneligible = true
        #expect(ModelListPresentation.make(i).providers.map(\.status) == ["Not available on this iPhone"])
        i.appleIneligible = false
        #expect(ModelListPresentation.make(i).providers.map(\.status) == ["Not in your list"])
    }

    /// Every line of the "Row statuses" table.
    @Test func everyRowStatusReads() {
        func status(_ row: ListedRow, device: String = "MacBook Pro", reason: LanguageUnavailableReason? = nil) -> String {
            ModelListPresentation.status(of: row, device: device, now: Self.now, ownReason: reason, locale: Self.en)
        }
        func listed(_ key: ModelKey, _ s: RowStatus?, mine: Bool = false, auto: Bool = true, away: Bool = false,
                    activeAt: Date = ModelListPresentationTests.now, reported: Bool = true) -> ListedRow {
            let d = Self.device(mine ? Self.mac : Self.mbp, .mac, [], auto: auto, away: away, activeAt: activeAt)
            return ListedRow(ref: RowRef(device: d.id, key: key), device: d, status: s, reported: reported,
                             readySince: nil, firstReported: Self.t0, displayModel: ModelList.displayModel(key),
                             identity: nil, isThisDevice: mine, explicit: true)
        }
        #expect(status(listed(.apple, .ready, mine: true), device: "this Mac") == "Ready")
        #expect(status(listed(.apple, .ready, activeAt: Self.now.addingTimeInterval(-300)))
                == "Ready · seen 5 minutes ago")
        #expect(status(listed(Self.qwen, .notRunning, mine: true)) == "Server not running")
        #expect(status(listed(Self.qwen, .notDownloaded)) == "Model not downloaded")
        #expect(status(listed(Self.lms, .notLoaded)) == "Not loaded in LM Studio")
        #expect(status(listed(.apple, .preparing)) == "Getting ready")
        #expect(status(listed(.apple, .aiOff)) == "Apple Intelligence is off")
        #expect(status(listed(.apple, .unavailable)) == "Not available on MacBook Pro")
        #expect(status(listed(Self.qwen, .unavailable, mine: true), reason: .notOnThisMac) == "Cloud model: not on this Mac")
        #expect(status(listed(Self.qwen, .unavailable, mine: true), reason: .addressRefused) == "Not an address on this Mac")
        #expect(status(listed(.apple, .ready, auto: false)) == "Summaries are off there")
        #expect(status(listed(.apple, .ready, away: true, activeAt: Self.now.addingTimeInterval(-60)))
                == "Not open now · seen 1 minute ago")
        #expect(status(listed(.apple, .ready, activeAt: Self.now.addingTimeInterval(-2 * 3600)))
                == "Not open now · seen 2 hours ago")
        let longAgo = Self.now.addingTimeInterval(-31 * 86_400)
        #expect(status(listed(.apple, .ready, activeAt: longAgo)).hasPrefix("Not seen since "))
        #expect(status(listed(.unknown("future|x|y"), nil)) == "Needs a newer version of Transcribe")
        #expect(status(listed(.apple, nil)) == "Needs a newer version of Transcribe", "a status code this build doesn't know")
        #expect(status(listed(.apple, nil, reported: false)) == "Not reported")
        // This device is never "not seen", whatever its stored row says.
        #expect(status(listed(.apple, .ready, mine: true, activeAt: longAgo), device: "this Mac") == "Ready")
        // A clock ahead on the other device reads as now.
        #expect(status(listed(.apple, .ready, activeAt: Self.now.addingTimeInterval(600)))
                == "Ready · seen now")
    }

    @Test func theMenusFollowThePlaceAndTheLoadingState() {
        let devices = [Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(Self.qwen), Self.row(Self.gemma)])]
        let p = ModelListPresentation.make(Self.inputs(devices))
        #expect(p.rows.map(\.canMoveToTop) == [false, true, true])
        #expect(p.rows.map(\.canMoveUp) == [false, true, true])
        #expect(p.rows.map(\.canMoveDown) == [true, true, false])
        #expect(p.rows.allSatisfy(\.canRemove) && p.canEdit && p.loadingNote == nil)
        // D3a: while the list loads from iCloud nothing can be chosen, and the note says why.
        let loading = ModelListPresentation.make(Self.inputs(devices, canEdit: false))
        #expect(loading.rows.allSatisfy { !$0.canMoveToTop && !$0.canMoveUp && !$0.canMoveDown && !$0.canRemove })
        #expect(!loading.canEdit && loading.loadingNote == "Loading your list from iCloud…")
        // With sync off there is nothing to load: no note, even when edits wait (no install id yet).
        #expect(ModelListPresentation.make(Self.inputs(devices, syncOn: false, canEdit: false)).loadingNote == nil)
    }

    // MARK: Opening a server's app

    @Test func theOpenButtonAndTheWhenNeededItem() {
        var i = Self.inputs([Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(Self.qwen, .notRunning),
                                                         Self.row(Self.lms, .ready)])])
        // Nothing installed: neither shows.
        var p = ModelListPresentation.make(i)
        #expect(p.rows.allSatisfy { $0.openApp == nil && $0.openWhenNeeded == nil })
        // Ollama installed, not running, its answer "open": the button and a checked item on qwen's row only.
        i.installedApps = [.ollama, .lmstudio]
        i.answers = [.ollama: .open, .lmstudio: .ask]
        p = ModelListPresentation.make(i)
        let ollama = ModelListPresentation.ServerApp(kind: .ollama, name: "Ollama", opensWhenNeeded: true)
        let lmStudio = ModelListPresentation.ServerApp(kind: .lmstudio, name: "LM Studio", opensWhenNeeded: false)
        #expect(p.rows.map(\.openApp) == [nil, ollama, nil])
        #expect(p.rows.map(\.openWhenNeeded) == [nil, ollama, lmStudio])
        // The app is running (its server is not): opening it again does nothing, so no button.
        i.runningApps = [.ollama]
        #expect(ModelListPresentation.make(i).rows[1].openApp == nil)
        // Another device's model server row never offers this Mac's app.
        var j = Self.inputs([Self.device(Self.mac, .mac, [Self.row(.apple)]),
                             Self.device(Self.mbp, .mac, [Self.row(Self.qwen, .notRunning)])])
        j.installedApps = [.ollama]
        #expect(ModelListPresentation.make(j).rows.allSatisfy { $0.openApp == nil && $0.openWhenNeeded == nil })
    }

    // MARK: Add Model

    @Test func addModelHoldsRemovedFoundAppsAndTheServerAddress() {
        let removed = SharedChoices(marks: [RowRef(device: Self.mbp, key: Self.gemma).string: .init(rev: 2, by: Self.mbp, gone: true)])
        var mbp = Self.device(Self.mbp, .mac, [Self.row(Self.qwen), Self.row(Self.gemma)], choices: removed)
        mbp.report?.name = "MacBook Pro"
        var i = Self.inputs([Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(Self.lms, .notRunning)]), mbp])
        i.offered = [Self.mlx]
        i.installedApps = [.ollama, .lmstudio]
        i.takesAddresses = true
        let p = ModelListPresentation.make(i)
        #expect(p.removed == [.removed(RowRef(device: Self.mbp, key: Self.gemma), title: "gemma3:12b on MacBook Pro")])
        #expect(p.found == [.found(RowRef(device: Self.mac, key: Self.mlx), title: "mlx-community/Qwen3-8B-4bit")])
        #expect(p.foundTitle == "Found on this Mac")
        // Ollama has no row on this Mac (qwen is the MacBook Pro's); LM Studio has one, whose own button opens it.
        #expect(p.apps == [.openApp(.ollama, title: "Open Ollama")])
        #expect(p.addServer == .addServer(title: "Add a Server Address…"))
        #expect(p.addNothing == nil)
        #expect(p.removedNote == "Removed models aren’t added again by themselves. Use Add Model to bring one back.")
        // An offered model already in the list is not offered again.
        var added = i
        added.list = ModelList.effective(selfID: Self.mac, devices: [
            Self.device(Self.mac, .mac, [Self.row(.apple), Self.row(Self.mlx)]), mbp], syncOn: true, now: Self.now)
        #expect(ModelListPresentation.make(added).found.isEmpty)
    }

    @Test func anAddModelMenuWithNothingSaysSo() {
        let p = ModelListPresentation.make(Self.inputs([Self.device(Self.mac, .mac, [Self.row(.apple)])], platform: .mac))
        #expect(p.removed.isEmpty && p.found.isEmpty && p.apps.isEmpty && p.addServer == nil)
        #expect(p.addNothing == "Models on your devices are added by themselves.")
        #expect(p.removedNote == nil)
        // The iPhone never offers a server address or an app, whatever it is told.
        var i = Self.inputs([Self.device(Self.mac, .iPhone, [Self.row(.apple)])], platform: .iPhone)
        i.takesAddresses = true
        i.installedApps = [.ollama]
        let phone = ModelListPresentation.make(i)
        #expect(phone.addServer == nil && phone.apps.isEmpty && phone.serverNote == nil)
    }

    // MARK: Notes and footnote

    @Test func notesFollowSyncAndTheList() {
        let synced = ModelListPresentation.make(Self.inputs([Self.device(Self.mac, .mac, [Self.row(.apple)])]))
        #expect(synced.syncOffNote == nil && synced.appleOnly && synced.emptyText == nil)
        #expect(synced.listNote
                == "Summaries use the first model in your list that’s ready, on any of your devices. Chat uses the first one that’s ready on this Mac. New models are added at the bottom.",
                "one row: nothing to drag")
        #expect(!synced.canReorder)
        #expect(synced.serverNote
                == "Transcribe sends transcript text only to model servers on this Mac. It can’t tell whether a server passes it on.")
        let off = ModelListPresentation.make(Self.inputs([
            Self.device(Self.mac, .mac, [Self.row(.apple)]), Self.device(Self.mbp, .mac, [Self.row(Self.qwen)]),
        ], syncOn: false))
        #expect(off.syncOffNote == "Sync with iCloud is off, so only this Mac's models are listed.")
        #expect(off.rows.map(\.ref) == [RowRef(device: Self.mac, key: .apple)], "only this Mac's rows (D7)")
        #expect(off.appleOnly)
        // An empty list on a device that can run Apple’s model (its row was removed): nothing will make summaries,
        // so not Apple's footnote ("made on this Mac by Apple's on-device model").
        let empty = ModelListPresentation.make(Self.inputs([Self.device(Self.mac, .mac, [])]))
        #expect(empty.rows.isEmpty && !empty.appleOnly && empty.firstReady == "No model ready")
        #expect(empty.emptyText == "No models yet. Models on this Mac are added by themselves when found.")
        // On a device that can't run Apple’s model, an empty list keeps the ineligible footnote.
        var ineligible = Self.inputs([Self.device(Self.mac, .mac, [])])
        ineligible.appleIneligible = true
        #expect(ModelListPresentation.make(ineligible).appleOnly)
        // An iPhone never finds models by itself.
        let emptyPhone = ModelListPresentation.make(Self.inputs([Self.device(Self.mac, .iPhone, [])], platform: .iPhone))
        #expect(emptyPhone.emptyText == "No models yet. Models on your Mac are listed here when Sync with iCloud is on.")
        let phone = ModelListPresentation.make(Self.inputs([Self.device(Self.mac, .iPhone, [Self.row(.apple, .aiOff)]),
                                                            Self.device(Self.mbp, .mac, [Self.row(Self.qwen)])],
                                                           platform: .iPhone))
        #expect(phone.firstReady == "qwen3:14b on your Mac")
        #expect(!phone.appleOnly)
        #expect(phone.listNote
                == "Summaries use the first model in your list that’s ready, on any of your devices. Chat uses the first one that’s ready on this iPhone. Drag to change the order; new models are added at the bottom.")
        #expect(phone.canReorder)
        // While the list loads from iCloud (D3a) nothing can be dragged; the note still says how, once it can.
        let loading = ModelListPresentation.make(Self.inputs([Self.device(Self.mac, .iPhone, [Self.row(.apple)]),
                                                              Self.device(Self.mbp, .mac, [Self.row(Self.qwen)])],
                                                             canEdit: false, platform: .iPhone))
        #expect(!loading.canReorder && loading.listNote.contains("Drag to change the order"))
    }

    /// The iPhone root's Models value names a row only while it can make a summary now: another device's ready row
    /// that reads "Not open now", "Not seen since" or "Summaries are off there" on the Models page is passed over.
    @Test func theFirstReadyRowIsOneThatCanRunNow() {
        let ownApple = Self.row(.apple)
        func first(_ other: DeviceSnapshot) -> String {
            ModelListPresentation.make(Self.inputs([other, Self.device(Self.mac, .iPhone, [ownApple])],
                                                   platform: .iPhone)).firstReady
        }
        var mbp = Self.device(Self.mbp, .mac, [Self.row(Self.qwen)], activeAt: Self.now.addingTimeInterval(-120))
        mbp.report?.name = "MacBook Pro"
        #expect(first(mbp) == "qwen3:14b on MacBook Pro")
        var stale = mbp
        stale.activeAt = Self.now.addingTimeInterval(-35 * 86_400)
        #expect(first(stale) == "Apple’s model on this iPhone", "not seen for 5 weeks")
        var old = mbp
        old.activeAt = Self.now.addingTimeInterval(-2 * 3600)
        #expect(first(old) == "Apple’s model on this iPhone", "seen 2 hours ago: not open now")
        var away = mbp
        away.report?.away = true
        #expect(first(away) == "Apple’s model on this iPhone", "asleep")
        var off = mbp
        off.report?.auto = false
        #expect(first(off) == "Apple’s model on this iPhone", "summaries are off there")
        // With nothing that can run now: "No model ready".
        let alone = ModelListPresentation.make(Self.inputs([stale, Self.device(Self.mac, .iPhone,
                                                                               [Self.row(.apple, .aiOff)])],
                                                           platform: .iPhone))
        #expect(alone.firstReady == "No model ready")
    }

    /// The Summaries page's handle dropped on a row: the dragged row takes the target's place, up or down; dropping it
    /// on itself, an unknown id or a place past the list moves nothing.
    @Test func aHandleDroppedOnARowTakesItsPlace() {
        let ids = ["a", "b", "c", "d"]
        #expect(ModelListPresentation.dropTarget(dragged: "b", onto: 0, ids: ids).map { [$0.row, $0.place] } == [1, 0])
        #expect(ModelListPresentation.dropTarget(dragged: "a", onto: 3, ids: ids).map { [$0.row, $0.place] } == [0, 3])
        #expect(ModelListPresentation.dropTarget(dragged: "c", onto: 2, ids: ids) == nil)
        #expect(ModelListPresentation.dropTarget(dragged: "x", onto: 0, ids: ids) == nil)
        #expect(ModelListPresentation.dropTarget(dragged: "a", onto: 4, ids: ids) == nil)
        #expect(ModelListPresentation.dropTarget(dragged: "a", onto: -1, ids: ids) == nil)
    }

    // MARK: The wait field and the instructions editor

    /// The custom field takes 1 to 1,440: "Use the next one" is how not to wait, so 0 shows the hint.
    @Test func theWaitFieldTakesWholeMinutesFrom1To1440() {
        for (text, minutes) in [("1", 1), ("10", 10), (" 1440 ", 1440), ("007", 7)] {
            #expect(WaitEntry.minutes(text) == minutes, "\(text)")
        }
        for bad in ["", " ", "0", "00", "-1", "1441", "1.5", "10 min", "ten", "１０", "99999999999999999999", "+5"] {
            #expect(WaitEntry.minutes(bad) == nil, "\(bad)")
        }
        #expect(WaitEntry.unit("1") == "minute" && WaitEntry.unit(" 1 ") == "minute")
        #expect(WaitEntry.unit("20") == "minutes" && WaitEntry.unit("") == "minutes" && WaitEntry.unit("x") == "minutes")
    }

    /// "If a preferred model isn’t ready": the menu, top first; a stored wait shows as its preset, else as Custom with
    /// the minutes in the field; choosing a preset stores its minutes; the footnote follows the stored wait.
    @Test func theWaitChoiceShowsTheStoredMinutes() {
        #expect(WaitChoice.all.map(\.title) == ["Use the next one", "Wait up to 5 minutes", "Wait up to 15 minutes",
                                                "Wait up to 30 minutes", "Wait up to 1 hour", "Custom…"])
        #expect(WaitChoice.all.map(\.id) == ["useNext", "5", "15", "30", "60", "custom"])
        #expect(WaitChoice.all.map(\.minutes) == [0, 5, 15, 30, 60, nil])
        #expect(WaitChoice(minutes: 0) == .useNext && WaitChoice(minutes: -3) == .useNext)
        for preset in WaitChoice.presets { #expect(WaitChoice(minutes: preset) == .upTo(preset)) }
        for other in [1, 20, 45, 90, 120, 1440] { #expect(WaitChoice(minutes: other) == .custom, "\(other)") }
        #expect(WaitChoice.useNext.value == "Use the next one" && WaitChoice.upTo(60).value == "Wait up to 1 hour")
        #expect(WaitChoice.custom.value == "Custom")
        #expect(WaitChoice.fieldText(minutes: 0) == "" && WaitChoice.fieldText(minutes: 15) == "", "not a custom wait")
        #expect(WaitChoice.fieldText(minutes: 20) == "20")

        #expect(WaitChoice.footnote(minutes: 0)
                == "Summaries are made straight away by the first model in your list that’s ready.")
        #expect(WaitChoice.footnote(minutes: 15)
                == "If a model higher in your list isn’t ready (its device may be asleep), summaries wait up to 15 minutes for it, then use the next one that’s ready.")
        #expect(WaitChoice.footnote(minutes: 60).contains("wait up to 1 hour for it"))
        #expect(WaitChoice.footnote(minutes: 1).contains("wait up to 1 minute for it"))
        #expect(WaitChoice.footnote(minutes: 90).contains("wait up to 90 minutes for it"))
        #expect(WaitChoice.footnote(minutes: 1440).contains("wait up to 24 hours for it"))
        for text in WaitChoice.all.map(\.title) + [WaitChoice.footnote(minutes: 0), WaitChoice.footnote(minutes: 20)] {
            #expect(!text.contains("higher up") && !text.contains("0 means"), "\(text)")
        }
    }

    @Test func theInstructionsEditorSavesOnlyAChange() {
        let saved = SummaryPrompts.defaultGuidance
        #expect(!InstructionsDraft.canSave(saved, saved: saved, canEdit: true), "unchanged")
        #expect(!InstructionsDraft.canSave(" \(saved)\n", saved: saved, canEdit: true), "unchanged once cleaned")
        #expect(InstructionsDraft.canSave("Keep it short.", saved: saved, canEdit: true))
        #expect(!InstructionsDraft.canSave("Keep it short.", saved: saved, canEdit: false), "the list is loading")
        #expect(!InstructionsDraft.canSave("  \n ", saved: saved, canEdit: true), "empty")
        let long = String(repeating: "a", count: 1_001)
        #expect(!InstructionsDraft.canSave(long, saved: saved, canEdit: true) && InstructionsDraft.isTooLong(long))
        let lines = (1...21).map { "Line \($0)" }.joined(separator: "\n")
        #expect(!InstructionsDraft.canSave(lines, saved: saved, canEdit: true) && InstructionsDraft.hasTooManyLines(lines))
        #expect(!InstructionsDraft.hasTooManyLines((1...20).map { "Line \($0)" }.joined(separator: "\n")))
        // Reset to Default fills in the default text: from a custom text that is a change, and saves the default.
        #expect(InstructionsDraft.canSave(saved, saved: "Keep it short.", canEdit: true))
        #expect(InstructionsDraft.count("") == "0 of 1,000")
        #expect(InstructionsDraft.count(" ab\u{7}c ") == "3 of 1,000", "counted as it would be saved")
        #expect(InstructionsDraft.count(long) == "1,001 of 1,000")
    }

    /// The editor opened while the list was loading holds the default text; the account's custom text then arrives.
    /// Untouched, the editor shows the new text and Save stays off (it would write the old text back over it); once
    /// the user typed, their text is kept.
    @Test func anUntouchedEditorFollowsANewerSavedText() {
        let old = SummaryPrompts.defaultGuidance
        let custom = "Keep it under 5 points."
        // Without following, the old text would now differ from what is saved and Save would turn on.
        #expect(InstructionsDraft.canSave(old, saved: custom, canEdit: true))
        let next = InstructionsDraft.following(text: old, loaded: old, saved: custom)
        #expect(next.text == custom && next.loaded == custom)
        #expect(!InstructionsDraft.canSave(next.text, saved: custom, canEdit: true))
        // Typed: kept as typed, and the baseline moves, so a later change does not replace it either.
        let typed = InstructionsDraft.following(text: "Use British spelling.", loaded: old, saved: custom)
        #expect(typed.text == "Use British spelling." && typed.loaded == custom)
        let later = InstructionsDraft.following(text: typed.text, loaded: typed.loaded, saved: old)
        #expect(later.text == "Use British spelling." && later.loaded == old)
    }

    // MARK: Through the ranking

    /// `ModelRanking.presentation` over the fake source and opener: this Mac's servers and apps reach the card, and
    /// an offered model added from Add Model becomes a ready row of the source (`chosenOffered`).
    @Test func theRankingGathersThisMacsServersAndApps() throws {
        let d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
        defer { d.cleanup() }
        let source = FakeLocalModelSource(rows: [LocalRow(key: Self.qwen, status: .notRunning, displayName: "qwen3:14b")],
                                          offered: [Self.mlx])
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: source, platform: .mac)
        let ranking = ModelRanking(store: d.store, providers: providers,
                                   heartbeat: DeviceHeartbeat(store: d.store, appVersion: "0.6.0"),
                                   settings: d.settings, clock: d.clock.appClock)
        let opener = FakeServerAppOpener(installed: [.ollama, .lmstudio])
        d.settings.serverApps = ["ollama": "open"]
        var p = ranking.presentation(opener: opener, locale: Self.en)
        #expect(p.rows.map(\.title) == ["1. Apple’s model", "2. qwen3:14b"])
        #expect(p.rows[1].openApp?.kind == .ollama && p.rows[1].openWhenNeeded?.opensWhenNeeded == true)
        #expect(p.apps == [.openApp(.lmstudio, title: "Open LM Studio")])
        #expect(p.addServer == .addServer(title: "Add a Server Address…"), "the fake takes typed addresses")
        #expect(p.syncOffNote != nil && ranking.editable && !ranking.listsOtherDevices)
        guard case .found(let ref, _)? = p.found.first else { Issue.record("mlx is not offered"); return }
        #expect(ranking.add(ref) == .saved)
        #expect(source.chosenOffered == [Self.mlx])
        p = ranking.presentation(opener: opener, locale: Self.en)
        #expect(p.found.isEmpty)
        #expect(p.rows.last?.subtitle == "on this Mac · Ready", "the source made it a ready row")
        #expect(ranking.ownReady.contains(ref))
        // Removed again: offered again, and under Add Model as removed.
        #expect(ranking.remove(ref) == .saved)
        p = ranking.presentation(opener: opener, locale: Self.en)
        #expect(source.offered == [Self.mlx] && source.chosenOffered.isEmpty)
        #expect(p.removed.map(\.title) == ["mlx-community/Qwen3-8B-4bit on this Mac"])
        #expect(!ranking.ownRowsAreOnlyApple)
    }

    /// The card reads whether it can be edited and whether sync is on from the ranking's observed mirrors, so a change
    /// of the sync state alone (the first fetch ending, sync turned on) wakes a view that built the presentation, even
    /// when the list itself did not change.
    @Test func aChangeOfTheSyncStateAloneWakesTheCard() throws {
        let d = try FakeDevice("A", cloud: FakeCloud(), channel: CaptureChannel.mac, platform: .mac)
        defer { d.cleanup() }
        let beat = DeviceHeartbeat(store: d.store, appVersion: "0.6.0")
        final class Box { var state = HeartbeatSyncState(syncOn: true, account: "acct", listReady: false) }
        let box = Box()
        beat.sync = { box.state }
        let providers = LanguageProviders(onDevice: FakeLanguageProvider(), local: nil, platform: .mac)
        let ranking = ModelRanking(store: d.store, providers: providers, heartbeat: beat, settings: d.settings,
                                   clock: d.clock.appClock)
        var p = ranking.presentation(opener: nil, locale: Self.en)
        #expect(!p.canEdit && p.loadingNote == "Loading your list from iCloud…" && p.syncOffNote == nil)

        // The first fetch ends with nothing new: only `editable` changes.
        let woken = JobFlag()
        withObservationTracking { _ = ranking.presentation(opener: nil, locale: Self.en) } onChange: { woken.set(true) }
        let before = ranking.effective
        box.state.listReady = true
        ranking.refresh()
        #expect(ranking.effective == before, "the list itself is the same")
        #expect(woken.isOn, "the card hears that it can be edited now")
        p = ranking.presentation(opener: nil, locale: Self.en)
        #expect(p.canEdit && p.loadingNote == nil && p.rows.allSatisfy(\.canRemove))

        // Sync turned off: only `listsOtherDevices` (and nothing else the card reads) changes.
        let wokenAgain = JobFlag()
        withObservationTracking { _ = ranking.presentation(opener: nil, locale: Self.en) } onChange: {
            wokenAgain.set(true)
        }
        box.state = HeartbeatSyncState(syncOn: false, account: "acct", listReady: true)
        ranking.refresh()
        #expect(wokenAgain.isOn, "the card hears that sync is off")
        #expect(ranking.presentation(opener: nil, locale: Self.en).syncOffNote
                == "Sync with iCloud is off, so only this Mac's models are listed.")
    }

    /// Settings' "Open {App}" opens the app at once (no 10-minute wait: the user asked) and looks at its servers;
    /// "Open {App} When Needed" keeps the answer for the app on this Mac.
    @Test func settingsOpensAnAppAndKeepsTheAnswer() async throws {
        let local = FakeLocalModelSource(rows: [LocalRow(key: Self.qwen, status: .notRunning, displayName: "qwen3:14b")])
        let opener = FakeServerAppOpener(installed: [.ollama])
        let s = try SummaryApp(localModelSource: local, opener: opener)
        defer { s.cleanUp() }
        await s.launch()
        s.jobs.openServerApp(.ollama)
        s.jobs.openServerApp(.ollama)
        #expect(opener.opened == [.ollama, .ollama] && local.looks == [.ollama, .ollama])
        s.jobs.setOpensWhenNeeded(.ollama, true)
        #expect(s.app.settings.serverAppAnswer(.ollama) == .open)
        s.jobs.setOpensWhenNeeded(.ollama, false)
        #expect(s.app.settings.serverAppAnswer(.ollama) == .never)
    }

    // MARK: The fake run's data

    /// The `modelsSyncOff` seed stores the three other devices of `modelsAcrossDevices`: read with sync on they make
    /// the account's list (rev 3, gemma3:12b removed, custom instructions); with sync off only this device's rows.
    @Test func theSeededDevicesMakeTheAccountsList() throws {
        let h = try WP3Harness(channel: CaptureChannel.mac)
        defer { h.cleanup() }
        try h.seed(.modelsSyncOff)
        let selfID = try #require(h.store.deviceRecordID)
        let devices = try h.store.modelDevices(syncOn: false, accountHash: nil)
        #expect(Set(devices.map(\.id)) == [Seeds.ID.modelsMacBookPro, Seeds.ID.modelsIPhone, Seeds.ID.modelsOlderMac])
        let list = ModelList.effective(selfID: selfID, devices: devices, syncOn: true, now: Seeds.Dates.d)
        let mbp = Seeds.ID.modelsMacBookPro
        #expect(list.rows.map(\.ref) == [RowRef(device: mbp, key: Self.qwen), RowRef(device: mbp, key: .apple),
                                         RowRef(device: Seeds.ID.modelsIPhone, key: .apple),
                                         RowRef(device: Seeds.ID.modelsOlderMac, key: .apple)])
        #expect(list.hidden == [RowRef(device: mbp, key: Self.gemma)])
        #expect(list.listPart?.rev == 3 && list.waitMinutes == 0)
        #expect(list.promptText == Seeds.modelsCustomPrompt)
        let labels = ModelRanking.labels(devices: list.devices, selfID: selfID, selfPlatform: .mac)
        var i = ModelListPresentation.Inputs(list: list, selfID: selfID, platform: .mac, labels: labels, syncOn: true,
                                             canEdit: true, now: Seeds.Dates.d)
        i.locale = Self.en
        let p = ModelListPresentation.make(i)
        #expect(p.rows.map(\.subtitle) == [
            "on MacBook Pro · Ready · seen 2 minutes ago",
            "on MacBook Pro · Ready · seen 2 minutes ago",
            "on your iPhone · Apple Intelligence is off",
            "on your other Mac · Not open now · seen yesterday",
        ])
        #expect(p.removed.map(\.title) == ["gemma3:12b on MacBook Pro"])
        // Sync off: none of them.
        #expect(ModelList.effective(selfID: selfID, devices: devices, syncOn: false, now: Seeds.Dates.d).rows.isEmpty)
    }

    /// `TRANSCRIBE_SYNC=fake:modelsAcrossDevices` puts the three `Device` records in the fake iCloud: the MacBook Pro's
    /// and the iPhone's with `models`, the older Mac's without (a V9 build), and the choices on the MacBook Pro's only.
    @Test func theScenarioPutsTheDevicesInTheFakeICloud() async throws {
        let setup = FakeCloud.scenario(.modelsAcrossDevices, clock: .frozen(Seeds.Dates.d))
        #expect(setup.startsOn)
        let cloud = await setup.transport.cloud
        let records = await cloud.records(account: FakeCloud.uiTestAccount)
        func fields(_ id: UUID) -> [String: SyncValue]? {
            records[SyncRecordID(type: .device, entityID: id).recordName]
        }
        let mbp = try #require(fields(Seeds.ID.modelsMacBookPro))
        let phone = try #require(fields(Seeds.ID.modelsIPhone))
        let older = try #require(fields(Seeds.ID.modelsOlderMac))
        #expect(records.count == 3)
        func has(_ f: [String: SyncValue], _ key: String) -> Bool {
            if case .bytes? = f[key] { return true }
            return false
        }
        #expect(has(mbp, "models") && has(mbp, "choices"))
        #expect(has(phone, "models") && !has(phone, "choices"))
        #expect(!has(older, "models") && !has(older, "choices"))
    }
}
