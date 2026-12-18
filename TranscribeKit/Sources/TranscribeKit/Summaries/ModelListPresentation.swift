import Foundation
import TranscribeCore

/// What Settings → Summaries shows of the model list (`model-providers.md` §8): each row's title, subtitle and status,
/// which of its menu items can be chosen, the Add Model menu, the notes and the footnote's kind. Pure: built from plain
/// values (`make`), so the views hold no rule of their own and every rule here is tested. `ModelRanking.presentation`
/// gathers the values on the main actor.
public struct ModelListPresentation: Sendable, Equatable {
    /// One row of the list card.
    public struct Row: Sendable, Equatable, Identifiable {
        /// The row the menus act on: this device's row of a group when it has one, else the group's first.
        public var ref: RowRef
        public var id: String { ref.string }
        /// The list's rows this row stands for: itself, or a Claude model's row on each device (`ModelList.groupKey`),
        /// shown once "on all your devices". Every edit of `ref` acts on all of them.
        public var members: [RowRef]
        /// 0-based place in the list (the accessibility ids use it).
        public var index: Int
        /// 1-based place in the list: the row's badge (the first one drawn strongest).
        public var rank: Int
        /// The model as the list names it: "qwen3:14b", "Apple's model".
        public var model: String
        /// The rank and the model as one string, what VoiceOver reads first: "1. qwen3:14b".
        public var title: String
        /// The device as the list names it (D19): "this Mac", "MacBook Pro", "your iPhone".
        public var device: String
        /// The status (§8 "Row statuses"): "Ready", "Server not running", "Ready · seen 2 minutes ago", …
        public var status: String
        /// "on MacBook Pro · Ready · seen 2 minutes ago".
        public var subtitle: String
        public var isThisDevice: Bool
        public var canMoveToTop: Bool
        public var canMoveUp: Bool
        public var canMoveDown: Bool
        public var canRemove: Bool
        /// The trailing "Open {App}" button: the row is on this Mac, its server is not running, and its app is
        /// installed and not running.
        public var openApp: ServerApp?
        /// The menu's "Open {App} When Needed" item: a model server's row on this Mac whose app is installed.
        public var openWhenNeeded: ServerApp?
    }

    /// A model server's app (Ollama.app, LM Studio) as the list offers it.
    public struct ServerApp: Sendable, Equatable {
        public var kind: ServerKind
        /// "Ollama", "LM Studio".
        public var name: String
        /// The answer kept for it on this Mac is "open when needed" (D23).
        public var opensWhenNeeded: Bool
    }

    /// One item of the Add Model menu.
    public enum AddOption: Sendable, Equatable, Identifiable {
        /// A removed row: Add brings it back at the bottom (D6). Title "qwen3:14b on this Mac".
        case removed(RowRef, title: String)
        /// A model found on this Mac but not added by itself (`mlx_lm.server`, D21). Title: the model.
        case found(RowRef, title: String)
        /// An installed model server's app that is not running and has no row here: "Open Ollama" opens it, and its
        /// models are then added by themselves.
        case openApp(ServerKind, title: String)
        /// "Add a Server Address…" (the Mac only).
        case addServer(title: String)
        /// One of Claude's models: Add puts it on every device (`ModelRanking.addClaude`). Title "Claude Opus 5.5".
        case claude(model: String, title: String)
        /// "Add Your Claude API Key…": opens the key sheet, with no key on this device.
        case claudeKey(title: String)

        public var id: String {
            switch self {
            case .removed(let ref, _): "removed|" + ref.string
            case .found(let ref, _): "found|" + ref.string
            case .openApp(let kind, _): "app|" + kind.rawValue
            case .addServer: "server"
            case .claude(let model, _): "claude|" + model
            case .claudeKey: "claudeKey"
            }
        }

        public var title: String {
            switch self {
            case .removed(_, let title), .found(_, let title), .openApp(_, let title), .addServer(let title),
                 .claude(_, let title), .claudeKey(let title): title
            }
        }
    }

    public var rows: [Row]
    /// Removed rows, by their string.
    public var removed: [AddOption]
    /// Found but not added (`mlx_lm.server`): the menu's "Found on this Mac" section.
    public var found: [AddOption]
    /// Installed server apps that are not running and have no rows here.
    public var apps: [AddOption]
    /// "Add a Server Address…", on a Mac whose source takes typed addresses.
    public var addServer: AddOption?
    /// Add Model's Claude section: the key's models not yet listed on this device, or the key item with no key. Empty
    /// without a hosted source.
    public var claude: [AddOption] = []
    /// Settings' Claude API key row, nil without a hosted source.
    public var claudeKey: ClaudeKeyRow?
    /// What a Claude row sends and who pays, while a Claude row is listed.
    public var claudeNote: String?

    /// Settings → Models → Providers (2026-12-18): one row per place models come from, top to bottom Apple
    /// Intelligence, Anthropic (Claude) where this build has it, and on the Mac the model servers on this Mac.
    public var providers: [Provider] = []

    public enum ProviderKind: String, Sendable, Equatable {
        case apple, anthropic, servers
    }

    public struct Provider: Sendable, Equatable, Identifiable {
        public var kind: ProviderKind
        public var title: String
        /// "Ready", "Added · …7Qx · 2 models in your list", "Key not accepted", "3 models in your list".
        public var status: String
        /// Drawn amber: a refused key, or no credit left.
        public var isProblem: Bool
        public var id: String { kind.rawValue }

        public init(kind: ProviderKind, title: String, status: String, isProblem: Bool = false) {
            self.kind = kind; self.title = title; self.status = status; self.isProblem = isProblem
        }
    }

    /// Settings → Models → Claude API key.
    public struct ClaudeKeyRow: Sendable, Equatable {
        public var state: HostedKeyState
        /// "Added · …a1B2", "Not added", "Key not accepted".
        public var status: String
        public var hasKey: Bool
    }

    /// The heading of `found` ("Found on this Mac").
    public var foundTitle: String
    /// The one disabled item when the menu has nothing else: "Models on your devices are added by themselves."
    public var addNothing: String?
    /// Edits can be made now (D3a). While false the menus are disabled.
    public var canEdit: Bool
    /// The rows can be dragged into another order: edits can be made and there are two rows or more. The grips show
    /// and the drag works only then.
    public var canReorder: Bool
    /// "Loading your list from iCloud…" while sync is on and the list can't be edited yet.
    public var loadingNote: String?
    /// The one row of an empty list.
    public var emptyText: String?
    /// "Removed models aren't added again by themselves…", while anything is removed.
    public var removedNote: String?
    public var listNote: String
    /// With sync off: "Sync with iCloud is off, so only this Mac's models are listed."
    public var syncOffNote: String?
    /// The Mac's note on what a model server receives.
    public var serverNote: String?
    /// Every visible row is Apple's model: the section keeps Apple's footnotes. An empty list counts only on a device
    /// that can't run Apple's model (its ineligible footnote); otherwise the list's footnote, since Apple's would say
    /// summaries are made by Apple's model when nothing will make them.
    public var appleOnly: Bool
    /// The iPhone root's Models row: the first row that can make a summary now ("qwen3:14b on MacBook Pro"), else "No
    /// model ready". This device's rows that are ready; another device's only while its status reads "Ready · seen …"
    /// (the chooser's test, `ModelChooser.isAvailable`: not away, automatic summaries on, seen within `freshFor`).
    public var firstReady: String
    /// The order for the Mac's UI tests (`settings.summaries.order`): each row's key and device, top first.
    public var order: String

    /// Everything the presentation is built from, as plain values.
    public struct Inputs: Sendable {
        public var list: EffectiveList
        public var selfID: UUID
        public var platform: DevicePlatform
        /// How the list names each device (`ModelRanking.labels`).
        public var labels: [UUID: String]
        public var syncOn: Bool
        public var canEdit: Bool
        public var now: Date
        /// This Mac's offered models (`LocalModelSource.offered`).
        public var offered: [ModelKey] = []
        /// The server kind of this Mac's local keys (`LocalModelSource.serverKind`).
        public var serverKinds: [ModelKey: ServerKind] = [:]
        public var installedApps: Set<ServerKind> = []
        public var runningApps: Set<ServerKind> = []
        /// The answer kept per server app on this Mac (`settings.serverApps`).
        public var answers: [ServerKind: ServerAppAnswer] = [:]
        /// Why this device's own `u` rows are not available, from their providers (a cloud model, a refused address).
        public var ownReasons: [ModelKey: LanguageUnavailableReason] = [:]
        /// The source takes typed server addresses (`LocalServerAddressBook`).
        public var takesAddresses = false
        /// This device can't run Apple's model at all (`deviceNotEligible`), so it has no Apple row.
        public var appleIneligible = false
        /// Claude on this device (`HostedModelSource`): nil without one.
        public var claudeKey: HostedKeyState?
        public var claudeKeyHint: String?
        public var claudeOffered: [HostedModelOption] = []
        public var locale: Locale = .current

        public init(list: EffectiveList, selfID: UUID, platform: DevicePlatform, labels: [UUID: String], syncOn: Bool,
                    canEdit: Bool, now: Date) {
            self.list = list; self.selfID = selfID; self.platform = platform; self.labels = labels
            self.syncOn = syncOn; self.canEdit = canEdit; self.now = now
        }
    }

    /// The server apps Transcribe can open (D23), in the menu's order.
    static let openableApps: [ServerKind] = [.ollama, .lmstudio]

    public static func make(_ i: Inputs) -> ModelListPresentation {
        let copy = SummaryCopy(platform: i.platform)
        let visible = i.list.rows
        func label(_ device: UUID) -> String {
            i.labels[device] ?? (device == i.selfID ? "this \(i.platform.noun)" : "another device")
        }
        func app(_ kind: ServerKind) -> ServerApp? {
            SummaryCopy.serverAppName(kind).map {
                ServerApp(kind: kind, name: $0, opensWhenNeeded: i.answers[kind] == .open)
            }
        }
        func kind(of key: ModelKey) -> ServerKind? {
            if let k = i.serverKinds[key] { return k }
            if case .local(let server, _) = key { return server }
            return nil
        }

        // A Claude model's rows, one per device, are one place and one row "on all your devices", with this device's
        // status when it has a row of it (`ModelList.groupKey`, Liam 2026-12-18).
        let byRef = Dictionary(visible.map { ($0.ref, $0) }, uniquingKeysWith: { a, _ in a })
        let places = ModelList.places(visible.map(\.ref))
        var rows: [Row] = []
        for (n, members) in places.enumerated() {
            let own = members.first { $0.device == i.selfID }
            guard let row = byRef[own ?? members[0]] else { continue }
            let grouped = ModelList.groupKey(row.ref.key) != nil && i.syncOn
            let device = grouped ? SummaryCopy.allYourDevices : label(row.ref.device)
            let status = Self.status(of: row, device: label(row.ref.device), now: i.now,
                                     ownReason: i.ownReasons[row.ref.key], locale: i.locale)
            var openApp: ServerApp?, whenNeeded: ServerApp?
            if row.isThisDevice, case .local = row.ref.key, let k = kind(of: row.ref.key),
               i.installedApps.contains(k), let a = app(k) {
                whenNeeded = a
                if row.status == .notRunning, !i.runningApps.contains(k) { openApp = a }
            }
            rows.append(Row(ref: row.ref, members: members, index: n, rank: n + 1, model: row.displayModel,
                            title: SummaryCopy.rowTitle(n + 1, model: row.displayModel),
                            device: device, status: status,
                            subtitle: SummaryCopy.rowSubtitle(device: device, status: status),
                            isThisDevice: row.isThisDevice,
                            canMoveToTop: i.canEdit && n > 0, canMoveUp: i.canEdit && n > 0,
                            canMoveDown: i.canEdit && n < places.count - 1, canRemove: i.canEdit,
                            openApp: openApp, openWhenNeeded: whenNeeded))
        }

        // A removed Claude model comes back from Add Model's Claude section, on every device (`addClaude`), not as one
        // removed row per device; without a hosted source it stays here.
        let removed: [AddOption] = i.list.hidden.compactMap { ref in
            if i.claudeKey != nil, ModelList.groupKey(ref.key) != nil { return nil }
            return .removed(ref, title: SummaryCopy.modelOnDevice(ModelList.displayModel(ref.key),
                                                                  device: label(ref.device)))
        }
        let listed = Set(visible.map(\.ref))
        let hidden = Set(i.list.hidden)
        var seenFound = Set<RowRef>()
        let found: [AddOption] = i.offered.compactMap { key in
            let ref = RowRef(device: i.selfID, key: key)
            guard !listed.contains(ref), !hidden.contains(ref), seenFound.insert(ref).inserted else { return nil }
            return .found(ref, title: ModelList.displayModel(key))
        }
        let ownKinds = Set(visible.filter(\.isThisDevice).compactMap { kind(of: $0.ref.key) })
        let apps: [AddOption] = Self.openableApps.compactMap { k in
            guard i.platform == .mac, i.installedApps.contains(k), !i.runningApps.contains(k), !ownKinds.contains(k),
                  let name = SummaryCopy.serverAppName(k) else { return nil }
            return .openApp(k, title: SummaryCopy.openApp(name))
        }
        let addServer: AddOption? = i.platform == .mac && i.takesAddresses
            ? .addServer(title: SummaryCopy.addServerAddress) : nil
        var claude: [AddOption] = []
        if let state = i.claudeKey {
            if state == .none {
                claude = [.claudeKey(title: SummaryCopy.claudeAddKey)]
            } else {
                claude = i.claudeOffered.compactMap { option in
                    guard !visible.contains(where: { $0.ref.key == option.key }) else { return nil }
                    return .claude(model: option.model, title: option.displayName)
                }
            }
        }
        let nothing = removed.isEmpty && found.isEmpty && apps.isEmpty && addServer == nil && claude.isEmpty

        let firstReady = visible.first { row in
            guard row.ref.key.isChoosable, row.status == .ready else { return false }
            return row.isThisDevice || ModelChooser.isAvailable(row, createdAt: i.now, now: i.now)
        }.map {
            let device = ModelList.groupKey($0.ref.key) != nil && i.syncOn ? SummaryCopy.allYourDevices
                : label($0.ref.device)
            return SummaryCopy.modelOnDevice($0.displayModel, device: device)
        } ?? SummaryCopy.noModelReady

        var made = ModelListPresentation(
            rows: rows, removed: removed, found: found, apps: apps, addServer: addServer, foundTitle: copy.foundHere,
            addNothing: nothing ? SummaryCopy.addedByThemselves : nil, canEdit: i.canEdit,
            canReorder: i.canEdit && places.count >= 2,
            loadingNote: !i.canEdit && i.syncOn ? SummaryCopy.listLoading : nil,
            emptyText: visible.isEmpty ? copy.emptyList : nil,
            removedNote: i.list.hidden.isEmpty ? nil : SummaryCopy.removedNote,
            listNote: copy.listNote(reorderable: places.count >= 2),
            syncOffNote: i.syncOn ? nil : copy.syncOffNote,
            serverNote: i.platform == .mac ? SummaryCopy.serverNote : nil,
            appleOnly: visible.isEmpty ? i.appleIneligible : visible.allSatisfy { $0.ref.key == .apple },
            firstReady: firstReady,
            order: rows.map { "\($0.ref.key.raw) on \($0.device)" }.joined(separator: "; "))
        made.claude = claude
        if let state = i.claudeKey {
            made.claudeKey = ClaudeKeyRow(state: state,
                                          status: SummaryCopy.claudeKeyStatus(state, hint: i.claudeKeyHint),
                                          hasKey: state != .none)
        }
        if visible.contains(where: { ClaudeModels.isClaude($0.ref.key) }) { made.claudeNote = SummaryCopy.claudeNote }
        made.providers = makeProviders(i, rows: rows, keyRow: made.claudeKey)
        return made
    }

    /// The providers card (`model-providers-ui.md` "Models and Summaries"). Apple: this device's Apple row's status,
    /// "Not available on this iPhone" where Apple's model can't run, else "Not in your list". Anthropic (only where
    /// this build has Claude): the key's status, with how many Claude models the list holds once a key is added.
    /// Servers (Mac only): how many of this Mac's server models the list holds, else "None found yet".
    static func makeProviders(_ i: Inputs, rows: [Row], keyRow: ClaudeKeyRow?) -> [Provider] {
        var made: [Provider] = []
        let apple: String
        if let row = rows.first(where: { $0.ref.key == .apple && $0.isThisDevice }) {
            apple = row.status
        } else if i.appleIneligible {
            apple = SummaryCopy.providerAppleUnavailable(i.platform.noun)
        } else {
            apple = SummaryCopy.providerNotListed
        }
        made.append(Provider(kind: .apple, title: SummaryCopy.providerApple, status: apple))
        if let keyRow {
            let claudeModels = Set(rows.compactMap { row -> String? in
                guard ClaudeModels.isClaude(row.ref.key), case .hosted(_, let model) = row.ref.key else { return nil }
                return model
            })
            var status = keyRow.status
            if keyRow.hasKey, !claudeModels.isEmpty {
                status += " · " + SummaryCopy.providerInList(claudeModels.count)
            }
            made.append(Provider(kind: .anthropic, title: SummaryCopy.providerAnthropic, status: status,
                                 isProblem: keyRow.state == .rejected || keyRow.state == .outOfCredit))
        }
        if i.platform == .mac {
            let own = rows.filter { row in
                guard row.isThisDevice, case .local = row.ref.key else { return false }
                return true
            }.count
            made.append(Provider(kind: .servers, title: SummaryCopy.providerServers,
                                 status: own > 0 ? SummaryCopy.providerInList(own) : SummaryCopy.providerServersNone))
        }
        return made
    }

    /// The iPhone's drag on the Summaries page (board S-iPhone-Summaries): a row's handle, carrying the row's id, dropped
    /// on another row takes that row's place. The row moved and its new 0-based place, or nil when the id is not in the
    /// list, the target is not a row, or the row is dropped on itself.
    public static func dropTarget(dragged id: String, onto target: Int, ids: [String]) -> (row: Int, place: Int)? {
        guard let row = ids.firstIndex(of: id), target >= 0, target < ids.count, target != row else { return nil }
        return (row, target)
    }

    /// A row's status (§8 "Row statuses"). A row of another device that is ready says when that device was last seen,
    /// and whether it can make summaries now: automatic summaries off there, or away (asleep, closed, in the
    /// background) or not seen for `SummaryPolicy.freshFor`. A device not seen for 30 days says since when, whatever
    /// its row's status.
    public static func status(of row: ListedRow, device: String, now: Date, ownReason: LanguageUnavailableReason? = nil,
                              locale: Locale = .current) -> String {
        if case .unknown = row.ref.key { return SummaryCopy.needsNewer }
        let activeAt = min(row.device.activeAt, now)
        if !row.isThisDevice, now.timeIntervalSince(activeAt) > ModelChooser.notSeenFor {
            let f = DateFormatter()
            f.locale = locale
            f.dateStyle = .medium
            f.timeStyle = .none
            return SummaryCopy.notSeenSince(f.string(from: activeAt))
        }
        guard let status = row.status else {
            // Reported with a status code this build does not know, or listed and not reported.
            return row.reported ? SummaryCopy.needsNewer : SummaryCopy.notReported
        }
        switch status {
        case .ready:
            guard !row.isThisDevice else { return SummaryCopy.ready }
            if !row.device.auto { return SummaryCopy.offThere }
            let seen = relative(activeAt, now: now, locale: locale)
            if row.device.away || now.timeIntervalSince(activeAt) > SummaryPolicy.freshFor {
                return SummaryCopy.notOpenSeen(seen)
            }
            return SummaryCopy.readySeen(seen)
        case .notRunning: return SummaryCopy.serverNotRunning
        case .notDownloaded: return SummaryCopy.modelNotDownloaded
        case .notLoaded: return SummaryCopy.notLoadedInLMStudio
        case .preparing: return SummaryCopy.gettingReady
        case .aiOff: return SummaryCopy.aiOff
        case .unavailable:
            switch ownReason {
            case .notOnThisMac?: return SummaryCopy.cloudModel
            case .addressRefused?: return SummaryCopy.addressNotOnThisMac
            case .keyRejected?: return SummaryCopy.claudeKeyRejectedShort
            case .outOfCredit?: return SummaryCopy.claudeOutOfCreditShort
            case .notSetUp? where ClaudeModels.isClaude(row.ref.key): return SummaryCopy.claudeNoKeyShort
            default: return SummaryCopy.notAvailableOn(device)
            }
        }
    }

    /// "2 minutes ago", "yesterday".
    static func relative(_ date: Date, now: Date, locale: Locale) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.dateTimeStyle = .named
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: now)
    }
}

/// "If a preferred model isn't ready" (D10, `model-providers-ui.md` "The wait"): the menu's choices over the stored
/// minutes (`ModelRanking.waitMinutes`, 0 to 1,440, 0 = don't wait), the row's value and the footnote. A stored value
/// that is not a preset reads as Custom, with the minutes in the field under it.
public enum WaitChoice: Hashable, Sendable, Identifiable {
    /// "Use the next one": 0 minutes, the default.
    case useNext
    /// "Wait up to 15 minutes": one of `presets`.
    case upTo(Int)
    /// "Custom…": the minutes field.
    case custom

    /// The presets, in minutes.
    public static let presets = [5, 15, 30, 60]
    /// The menu's items, top first.
    public static let all: [WaitChoice] = [.useNext] + presets.map { .upTo($0) } + [.custom]

    /// The choice that shows a stored wait.
    public init(minutes: Int) {
        if minutes <= 0 { self = .useNext } else if Self.presets.contains(minutes) { self = .upTo(minutes) } else {
            self = .custom
        }
    }

    /// The accessibility id's part: "useNext", "15", "custom".
    public var id: String {
        switch self {
        case .useNext: "useNext"
        case .upTo(let n): String(n)
        case .custom: "custom"
        }
    }

    /// The menu item: "Use the next one", "Wait up to 1 hour", "Custom…".
    public var title: String {
        switch self {
        case .useNext: SummaryCopy.waitUseNext
        case .upTo(let n): SummaryCopy.waitUpTo(n)
        case .custom: SummaryCopy.waitCustomItem
        }
    }

    /// The row's value while this choice shows: as its menu item, but "Custom" with no ellipsis.
    public var value: String { self == .custom ? SummaryCopy.waitCustomValue : title }

    /// What choosing it stores; nil for Custom, which stores what is typed in the field.
    public var minutes: Int? {
        switch self {
        case .useNext: 0
        case .upTo(let n): n
        case .custom: nil
        }
    }

    /// The footnote for a stored wait: what happens when a model higher in the list isn't ready.
    public static func footnote(minutes: Int) -> String {
        minutes <= 0 ? SummaryCopy.waitFootnoteNow : SummaryCopy.waitFootnote(minutes)
    }

    /// What the minutes field shows: a stored custom wait, else nothing (the field's prompt shows an example), so
    /// choosing Custom over a preset starts from an empty field, and leaving it empty keeps the preset.
    public static func fieldText(minutes: Int) -> String { WaitChoice(minutes: minutes) == .custom ? String(minutes) : "" }
}

/// The custom wait's field ("Wait up to [ 20 ] minutes", D10): what was typed, read as minutes.
public enum WaitEntry {
    /// A whole number of minutes from 1 to 1,440, spaces around it allowed; nil for anything else (the amber hint). 0
    /// is not taken here: "Use the next one" is how not to wait.
    public static func minutes(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 5, t.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(t),
              (1...ModelRowCodec.maxWaitMinutes).contains(n) else { return nil }
        return n
    }

    /// The word after the field: "minute" for 1, else "minutes" (also while the entry can't be read).
    public static func unit(_ text: String) -> String { SummaryCopy.minutesUnit(minutes(text)) }
}

/// The summary instructions editor (D25): its counter, its hint and whether Save can be pressed.
public enum InstructionsDraft {
    /// "250 of 1,000": the characters as they would be counted when saved (`SummaryPrompts.normalisedGuidance`).
    public static func count(_ text: String) -> String {
        SummaryCopy.instructionsCount(SummaryPrompts.normalisedGuidance(text).count)
    }

    /// Over the limit of characters (the counter shows in amber).
    public static func isTooLong(_ text: String) -> Bool { SummaryPrompts.guidanceProblem(text) == .tooLong }

    /// More than 20 lines: "Use at most 20 lines." shows in amber.
    public static func hasTooManyLines(_ text: String) -> Bool {
        SummaryPrompts.guidanceLines(SummaryPrompts.normalisedGuidance(text)) > SummaryPrompts.guidanceLineLimit
    }

    /// The editor's text and its baseline (what it last loaded) after the saved instructions changed while it shows
    /// (the list arriving from iCloud, another device's edit): a text still as loaded follows the new saved text, so
    /// Save never offers to write an old text back over it; a text the user changed is kept. The baseline moves to the
    /// saved text either way.
    public static func following(text: String, loaded: String, saved: String) -> (text: String, loaded: String) {
        (text == loaded ? saved : text, saved)
    }

    /// Save can be pressed: the list can be edited now, the text is not empty and within the limits, and saving it
    /// would change what is stored (`saved` is `ModelRanking.promptEditorText`).
    public static func canSave(_ text: String, saved: String, canEdit: Bool) -> Bool {
        guard canEdit, SummaryPrompts.guidanceProblem(text) == nil else { return false }
        return SummaryPrompts.cleanGuidance(text) != SummaryPrompts.cleanGuidance(saved)
    }
}
