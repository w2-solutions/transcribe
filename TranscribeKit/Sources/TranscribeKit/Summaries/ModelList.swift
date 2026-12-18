import Foundation
import TranscribeCore

/// One device of the model list, as its `Device` record says (`LibraryStore.modelDevices`).
public struct DeviceSnapshot: Sendable, Equatable {
    public var id: UUID
    public var platform: DevicePlatform
    public var createdAt: Date
    public var activeAt: Date
    /// nil: a V9 device, which gives one derived row (`ModelList.effective`, rule 3).
    public var report: DeviceReport?
    public var legacySummarizer: SummarizerState?
    public var legacyModel: String?
    /// Its copy of the shared choices. For this device: nil unless D29 lets it count.
    public var choices: SharedChoices?

    public init(id: UUID, platform: DevicePlatform, createdAt: Date, activeAt: Date, report: DeviceReport? = nil,
                legacySummarizer: SummarizerState? = nil, legacyModel: String? = nil, choices: SharedChoices? = nil) {
        self.id = id; self.platform = platform; self.createdAt = createdAt; self.activeAt = activeAt
        self.report = report; self.legacySummarizer = legacySummarizer; self.legacyModel = legacyModel
        self.choices = choices
    }

    /// Automatic summaries are on there (a V9 device: its state is not `off`).
    public var auto: Bool { report?.auto ?? (legacySummarizer != .off) }
    /// It reported that it is away (a Mac asleep or quitting, a handheld in the background). A V9 device never does.
    public var away: Bool { report?.away ?? false }
}

/// One row of the effective list.
public struct ListedRow: Sendable, Equatable {
    public var ref: RowRef
    public var device: DeviceSnapshot
    /// nil: not reported, or a status code this build does not know (both read as not ready).
    public var status: RowStatus?
    /// The device sent a report row for this key.
    public var reported: Bool
    public var readySince: Date?
    public var firstReported: Date
    /// The model as a row names it: the model id of a local or hosted row, "Apple's model" for Apple's.
    public var displayModel: String
    /// What the row writes in a summary's `by`, when its device said.
    public var identity: ModelChooser.Identity?
    public var isThisDevice: Bool
    /// It holds a place in the winning `list.rows` (false: appended in D5's order).
    public var explicit: Bool
}

/// The list every device reads (D1 to D7): the merged choices of the counted devices and their reported rows, in order.
public struct EffectiveList: Sendable, Equatable {
    /// The visible rows, top first.
    public var rows: [ListedRow]
    /// Rows whose winning mark is `gone`, of the devices that remain, ordered by their string.
    public var hidden: [RowRef]
    /// The merged marks: per row, the highest stamp.
    public var marks: [String: SharedChoices.Mark]
    /// The winning `list` and `prompt` parts (nil: none seen).
    public var listPart: SharedChoices.ListPart?
    public var promptPart: SharedChoices.PromptPart?
    /// The highest `rev` in any part of any remaining device's copy (D2: an edit writes this + 1).
    public var maxRev: Int64
    /// The devices that remain (every counted device with sync on, this device alone with it off).
    public var devices: [DeviceSnapshot]

    public static let empty = EffectiveList(rows: [], hidden: [], marks: [:], listPart: nil, promptPart: nil, maxRev: 0,
                                            devices: [])

    /// D10.
    public var waitMinutes: Int { listPart?.waitMin ?? 0 }
    /// nil: the default prompt.
    public var promptText: String? { promptPart?.text }
    public var listStamp: SharedChoices.Stamp? { listPart?.stamp }
    public var promptStamp: SharedChoices.Stamp? { promptPart?.stamp }
    /// No device has a `list`, a mark or a prompt.
    public var hasChoices: Bool { listPart != nil || promptPart != nil || !marks.isEmpty }
}

/// The list was edited past D28's limits even after trimming every mark it may: "Your model list is full. Remove a
/// model first."
public struct ListFull: Error, Equatable, Sendable {
    public init() {}
}

/// Builds the effective list from the device rows, and the new copy of the choices an edit writes (blueprint §2.2).
/// Pure.
public enum ModelList {
    /// A device not seen for this long gives up its marks first when the choices are over a limit (D28).
    public static let marksKeptFor: TimeInterval = 30 * 24 * 3600

    /// One edit of the list.
    public enum Edit: Sendable, Equatable {
        case moveToTop(RowRef), moveUp(RowRef), moveDown(RowRef)
        /// The iPhone's drag in Edit: the row's new 0-based place among the visible places (`places`, clamped to the list).
        case move(RowRef, to: Int)
        /// D6: a stamped `gone` mark; detection never writes one.
        case remove(RowRef)
        /// Add Model: a newer stamped mark that brings the row back, at the bottom.
        case add(RowRef)
        /// D10, clamped to 0…1,440 minutes.
        case setWait(Int)
        /// D25: nil (or Reset) is the default prompt.
        case setPrompt(String?)
    }

    // MARK: The effective list

    /// The list `selfID` reads from `devices` (`LibraryStore.modelDevices`, which already left out uncounted devices and
    /// applied D29 to this device's own copy). With `syncOn` false only this device remains (D7).
    ///
    /// 1. `list` and `prompt`: the highest stamp over the remaining devices' copies; `marks`: per row, the highest stamp.
    /// 2. Reported rows: a device's report rows, or for a V9 device one derived Apple row.
    /// 3. The order is the winning `list.rows` (rows whose device remains, kept even when not reported: status nil),
    ///    then the unlisted reported rows in D5's order: first reported (clamped to `now`), Macs first, device id, the
    ///    order of the device's report.
    ///    Rows whose winning mark is gone are left out.
    public static func effective(selfID: UUID, devices: [DeviceSnapshot], syncOn: Bool, now: Date) -> EffectiveList {
        var seen = Set<UUID>()
        let remaining = devices.filter { (syncOn || $0.id == selfID) && seen.insert($0.id).inserted }
        let byID = Dictionary(uniqueKeysWithValues: remaining.map { ($0.id, $0) })

        var listPart: SharedChoices.ListPart?, promptPart: SharedChoices.PromptPart?
        var marks: [String: SharedChoices.Mark] = [:]
        var maxRev: Int64 = 0
        for d in remaining {
            guard let c = d.choices else { continue }
            maxRev = max(maxRev, c.maxRev)
            if let l = c.list, listPart.map({ $0.stamp.isBefore(l.stamp) }) ?? true { listPart = l }
            if let p = c.prompt, promptPart.map({ $0.stamp.isBefore(p.stamp) }) ?? true { promptPart = p }
            for (ref, m) in c.marks {
                let key = canonical(ref)
                if marks[key].map({ $0.stamp.isBefore(m.stamp) }) ?? true { marks[key] = m }
            }
        }
        if var l = listPart {
            l.rows = canonicalRows(l.rows)
            listPart = l
        }
        let gone = Set(marks.filter(\.value.gone).keys)

        // Every reported row, by its ref string.
        var reported: [String: ListedRow] = [:]
        var reportedOrder: [String] = []
        for d in remaining {
            for row in reportedRows(of: d, selfID: selfID) where reported[row.ref.string] == nil {
                reported[row.ref.string] = row
                reportedOrder.append(row.ref.string)
            }
        }

        var rows: [ListedRow] = []
        var placed = Set<String>()
        for s in listPart?.rows ?? [] {
            guard !gone.contains(s), !placed.contains(s), let ref = RowRef(s), let device = byID[ref.device] else { continue }
            placed.insert(s)
            if var row = reported[s] {
                row.explicit = true
                rows.append(row)
            } else {
                rows.append(ListedRow(ref: ref, device: device, status: nil, reported: false, readySince: nil,
                                      firstReported: device.createdAt, displayModel: displayModel(ref.key),
                                      identity: nil, isThisDevice: ref.device == selfID, explicit: true))
            }
        }
        let unlisted = reportedOrder.filter { !placed.contains($0) && !gone.contains($0) }.compactMap { reported[$0] }
        let position = Dictionary(uniqueKeysWithValues: reportedOrder.enumerated().map { ($1, $0) })
        rows += unlisted.sorted { appendOrder($0, $1, now: now, position: position) }

        let hidden = gone.compactMap(RowRef.init).filter { byID[$0.device] != nil }.sorted { $0.string < $1.string }
        return EffectiveList(rows: rows, hidden: hidden, marks: marks, listPart: listPart, promptPart: promptPart,
                             maxRev: maxRev, devices: remaining)
    }

    /// D5: first reported (clamped to `now`), then Macs first, then device id, then the order the device reports its
    /// rows in, which is the order it found them (`position`: the index of each ref string in the reports), then key.
    /// Models found in one look share a second, so without the report's order they would land in the order of their
    /// names.
    static func appendOrder(_ a: ListedRow, _ b: ListedRow, now: Date, position: [String: Int] = [:]) -> Bool {
        let fa = min(a.firstReported, now), fb = min(b.firstReported, now)
        if fa != fb { return fa < fb }
        let ma = a.device.platform == .mac, mb = b.device.platform == .mac
        if ma != mb { return ma }
        if a.ref.device != b.ref.device { return a.ref.device.uuidString < b.ref.device.uuidString }
        let pa = position[a.ref.string] ?? .max, pb = position[b.ref.string] ?? .max
        if pa != pb { return pa < pb }
        return a.ref.key.raw < b.ref.key.raw
    }

    /// A device's rows: its report's (the first of each key), or, for a V9 device, one derived Apple row when its state
    /// is `ready`, `off`, `preparing` or `appleIntelligenceOff` and its model is Apple's (`off` reads as ready, with
    /// automatic summaries off on that device).
    static func reportedRows(of d: DeviceSnapshot, selfID: UUID) -> [ListedRow] {
        let mine = d.id == selfID
        guard let report = d.report else {
            guard let state = d.legacySummarizer, let model = d.legacyModel, model.hasPrefix("apple.") else { return [] }
            let status: RowStatus
            switch state {
            case .ready, .off: status = .ready
            case .preparing: status = .preparing
            case .appleIntelligenceOff: status = .aiOff
            case .unsupported: return []
            }
            return [ListedRow(ref: RowRef(device: d.id, key: .apple), device: d, status: status, reported: true,
                              readySince: nil, firstReported: d.createdAt, displayModel: displayModel(.apple),
                              identity: ModelChooser.Identity(provider: "apple", model: model), isThisDevice: mine,
                              explicit: false)]
        }
        var keys = Set<String>()
        return report.rows.compactMap { r in
            let key = ModelKey(r.k)
            guard keys.insert(key.raw).inserted else { return nil }
            let identity = r.p.flatMap { p in r.m.map { ModelChooser.Identity(provider: p, model: $0) } }
            return ListedRow(ref: RowRef(device: d.id, key: key), device: d, status: r.status, reported: true,
                             readySince: r.rs.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                             firstReported: Date(timeIntervalSince1970: TimeInterval(r.f)), displayModel: displayModel(key),
                             identity: identity, isThisDevice: mine, explicit: false)
        }
    }

    /// The model a row names.
    public static func displayModel(_ key: ModelKey) -> String {
        switch key {
        case .apple: "Apple’s model"
        case .local(_, let model): model
        case .hosted(let company, let model):
            company == ClaudeModels.company ? ClaudeModels.displayName(model) : model
        case .unknown(let raw): raw
        }
    }

    /// A ref string as this build writes it (the device id in capitals, a bare Ollama name with `:latest`), or the
    /// string itself when it is not a ref.
    static func canonical(_ s: String) -> String { RowRef(s)?.string ?? s }

    static func canonicalRows(_ rows: [String]) -> [String] {
        var seen = Set<String>()
        return rows.map(canonical).filter { seen.insert($0).inserted }
    }

    // MARK: Groups

    /// The key a row groups under, nil for a row that stands alone. A Claude model runs at Anthropic, not on the device,
    /// so its rows (one per device, `ModelRanking.addClaude`) are one place in the list: Settings shows them as one row
    /// "on all your devices", and every move or removal takes them together (Liam, 2026-12-18).
    public static func groupKey(_ key: ModelKey) -> ModelKey? { ClaudeModels.isClaude(key) ? key : nil }

    /// `refs` as places in the list, top first: a row that stands alone is a place of its own; the rows of one group are
    /// one place, where its first row is, in the order they come.
    public static func places(_ refs: [RowRef]) -> [[RowRef]] {
        var out: [[RowRef]] = []
        var at: [ModelKey: Int] = [:]
        for ref in refs {
            if let g = groupKey(ref.key) {
                if let i = at[g] { out[i].append(ref); continue }
                at[g] = out.count
            }
            out.append([ref])
        }
        return out
    }

    // MARK: Edits

    /// The copy of the choices this device writes for `op` (D2): the winners, with the part `op` changes stamped
    /// `(maxRev + 1, selfID)`. Within D28's limits, trimming only the marks D28 allows; otherwise `ListFull`.
    ///
    /// Moves reorder the visible rows among the places they hold in the stored order, so with sync off (only this
    /// device's rows visible) the other devices' rows keep their places (D7). A group (`groupKey`) is one place: a move
    /// takes all its rows together, so they end up next to each other. Remove takes the row (a group's rows: all of
    /// them) out of `list.rows` and marks it gone; Add marks it back and puts it at the bottom, or a group's row after
    /// the group's last row. A list write leaves out rows whose winning mark
    /// is gone (the mark keeps them hidden).
    public static func edit(_ list: EffectiveList, _ op: Edit, selfID: UUID, now: Date) -> Result<SharedChoices, ListFull> {
        // A winning prompt this build can't write (a newer build's longer instructions) is left out, so it never
        // blocks an edit of the list; its own device's copy still holds it.
        var c = withoutUnwritablePrompt(merged(own: nil, winners: list))
        let rev = list.maxRev + 1
        let gone = Set(list.marks.filter(\.value.gone).keys)
        let visible = list.rows.map(\.ref.string)
        let visibleSet = Set(visible)
        var full = (list.listPart?.rows ?? []).filter { !gone.contains($0) }
        let inFull = Set(full)
        full += visible.filter { !inFull.contains($0) }
        let wait = list.waitMinutes

        func reordered(_ order: [String]) -> [String] {
            var next = order.makeIterator()
            return full.map { visibleSet.contains($0) ? (next.next() ?? $0) : $0 }
        }
        /// Moves the place that holds `ref` (a group moves whole, and its rows come together), among the visible
        /// places.
        func move(_ ref: RowRef, to target: (Int) -> Int) -> [String] {
            var order = places(list.rows.map(\.ref)).map { $0.map(\.string) }
            guard let i = order.firstIndex(where: { $0.contains(ref.string) }) else { return full }
            let j = min(max(target(i), 0), order.count - 1)
            let s = order.remove(at: i)
            order.insert(s, at: j)
            return reordered(order.flatMap { $0 })
        }
        /// The row and, for a group, every row of it in the list or visible.
        func members(_ ref: RowRef) -> [String] {
            guard let g = groupKey(ref.key) else { return [ref.string] }
            var seen = Set<String>()
            return ([ref.string] + full + visible).filter { RowRef($0)?.key == g && seen.insert($0).inserted }
        }

        switch op {
        case .moveToTop(let r): c.list = .init(rev: rev, by: selfID, rows: move(r) { _ in 0 }, waitMin: wait)
        case .moveUp(let r): c.list = .init(rev: rev, by: selfID, rows: move(r) { $0 - 1 }, waitMin: wait)
        case .moveDown(let r): c.list = .init(rev: rev, by: selfID, rows: move(r) { $0 + 1 }, waitMin: wait)
        case .move(let r, let place): c.list = .init(rev: rev, by: selfID, rows: move(r) { _ in place }, waitMin: wait)
        case .remove(let r):
            let all = Set(members(r))
            for s in all { c.marks[s] = .init(rev: rev, by: selfID, gone: true) }
            c.list = .init(rev: rev, by: selfID, rows: full.filter { !all.contains($0) }, waitMin: wait)
        case .add(let r):
            c.marks[r.string] = .init(rev: rev, by: selfID, gone: false)
            var rows = full
            if !rows.contains(r.string) {
                // A group's new row joins it, after its last row; anything else goes to the bottom.
                if let g = groupKey(r.key), let last = rows.lastIndex(where: { RowRef($0)?.key == g }) {
                    rows.insert(r.string, at: last + 1)
                } else {
                    rows.append(r.string)
                }
            }
            c.list = .init(rev: rev, by: selfID, rows: rows, waitMin: wait)
        case .setWait(let minutes):
            c.list = .init(rev: rev, by: selfID, rows: full, waitMin: min(max(minutes, 0), ModelRowCodec.maxWaitMinutes))
        case .setPrompt(let text):
            // D25: stored cleaned (`SummaryPrompts.cleanGuidance`); the default text, or none, is stored as nil.
            c.prompt = .init(rev: rev, by: selfID, text: SummaryPrompts.customGuidance(text))
        }
        guard let fitted = fit(c, list: list, now: now) else { return .failure(ListFull()) }
        return .success(fitted)
    }

    /// `c` without its prompt part when this build can't write it: over `ModelRowCodec`'s limits, which only another
    /// build can produce (a decoded copy is not checked). The text is never cut, since a cut copy at the winner's stamp
    /// could win on the devices that can read it whole; it is only left out of this device's copy (the device that
    /// wrote it holds it, and this device uses it cleaned, `ModelRanking.promptText`). Otherwise every edit of the list,
    /// and the heartbeat's copying of the winners, would be refused as "list full" with no way out.
    static func withoutUnwritablePrompt(_ c: SharedChoices) -> SharedChoices {
        guard let text = c.prompt?.text,
              text.count > ModelRowCodec.maxPromptCharacters || text.utf8.count > ModelRowCodec.maxPromptBytes else {
            return c
        }
        var out = c
        out.prompt = nil
        return out
    }

    /// `c` within D28's limits: a mark may be trimmed only when its device is not one of `list.devices` or was last
    /// seen more than 30 days ago, and its row is not reported by any remaining device. nil when it still does not fit.
    public static func fit(_ c: SharedChoices, list: EffectiveList, now: Date) -> SharedChoices? {
        let devices = Dictionary(uniqueKeysWithValues: list.devices.map { ($0.id, $0) })
        let reported = Set(list.devices.flatMap { reportedRows(of: $0, selfID: UUID()).map(\.ref.string) })
        return ModelRowCodec.fit(c) { s in
            guard !reported.contains(s) else { return false }
            guard let ref = RowRef(s), let d = devices[ref.device] else { return true }
            return now.timeIntervalSince(d.activeAt) > marksKeptFor
        }
    }

    // MARK: Seed and adoption

    /// The first list (D5), written at rev 1 in this device's first V10 write when no `list` part is visible: the rows
    /// of `devices` (this one's and the counted devices'), Macs first, then by `createdAt` (then device id), Apple before
    /// local, then by first reported and the order the device reports them in.
    public static func seed(selfID: UUID, devices: [DeviceSnapshot]) -> SharedChoices.ListPart {
        let sortedDevices = devices.sorted { a, b in
            let ma = a.platform == .mac, mb = b.platform == .mac
            if ma != mb { return ma }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id.uuidString < b.id.uuidString
        }
        var seen = Set<String>()
        var rows: [String] = []
        for d in sortedDevices {
            // Of rows first reported in the same second, the one the device reports first (found first) comes first.
            let own = reportedRows(of: d, selfID: selfID).enumerated().sorted { a, b in
                let aa = a.element.ref.key == .apple, ba = b.element.ref.key == .apple
                if aa != ba { return aa }
                if a.element.firstReported != b.element.firstReported {
                    return a.element.firstReported < b.element.firstReported
                }
                return a.offset < b.offset
            }.map(\.element)
            for row in own where seen.insert(row.ref.string).inserted { rows.append(row.ref.string) }
        }
        return SharedChoices.ListPart(rev: 1, by: selfID, rows: Array(rows.prefix(ModelRowCodec.maxListRows)), waitMin: 0)
    }

    /// D2 adoption: `own` with the winners copied in, stamps unchanged: for `list` and `prompt` the higher stamp, for
    /// marks the higher stamp per row. Pass `own` only when it counts for the account the winners come from (D29).
    /// Two copies merged as the list merges them (D1): the higher stamp wins `list` and `prompt`, and each mark
    /// (by its row, canonical) keeps its higher stamp.
    public static func merged(_ a: SharedChoices, _ b: SharedChoices) -> SharedChoices {
        var c = a
        c.marks = [:]
        for (ref, m) in a.marks { c.marks[canonical(ref)] = m }
        if let l = b.list, c.list.map({ $0.stamp.isBefore(l.stamp) }) ?? true { c.list = l }
        if let p = b.prompt, c.prompt.map({ $0.stamp.isBefore(p.stamp) }) ?? true { c.prompt = p }
        for (ref, m) in b.marks {
            let key = canonical(ref)
            if c.marks[key].map({ $0.stamp.isBefore(m.stamp) }) ?? true { c.marks[key] = m }
        }
        return c
    }

    public static func merged(own: SharedChoices?, winners: EffectiveList) -> SharedChoices {
        var c = own ?? SharedChoices()
        if let l = winners.listPart, c.list.map({ $0.stamp.isBefore(l.stamp) }) ?? true { c.list = l }
        if let p = winners.promptPart, c.prompt.map({ $0.stamp.isBefore(p.stamp) }) ?? true { c.prompt = p }
        for (ref, m) in winners.marks where c.marks[ref].map({ $0.stamp.isBefore(m.stamp) }) ?? true { c.marks[ref] = m }
        return c
    }
}
