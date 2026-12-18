import Foundation

// The model list's synced values (`model-providers.md`, blueprint §2.1): what each device reports in its `Device`
// record's `models` field (`DeviceReport`), and its copy of the shared choices in `choices` (`SharedChoices`). Foundation
// only: the list builder, the chooser and the heartbeat read them in TranscribeKit.

/// The kind of model server a local row runs on (D22). Its raw value is part of a row's key, so it never changes.
public enum ServerKind: String, Sendable, Codable, CaseIterable {
    case ollama, lmstudio, llamacpp, mlx, other
}

/// What a row is, without the device (D4): written `apple`, `local|<server>|<model>` or `hosted|<company>|<model>`.
/// No address is in a key, and model ids are not versioned, so a port change or an OS update never makes a second row.
public enum ModelKey: Hashable, Sendable {
    /// Apple's on-device model (or the fake engine's provider in its place).
    case apple
    /// A model on a server on that Mac. A bare Ollama name gets `:latest` (`normalisedModel`).
    case local(server: ServerKind, model: String)
    /// A hosted model reached with the user's own API key. Only Anthropic's (`ClaudeModels.company`) are produced and
    /// chosen; any other company is parsed and kept in place, never chosen (`claude-summaries.md`).
    case hosted(company: String, model: String)
    /// A key of a newer build: kept in its place, reads "Needs a newer version of Transcribe", never chosen.
    case unknown(String)

    /// A key is at most this many UTF-8 bytes; a longer one is never reported.
    public static let maxKeyBytes = 160
    /// A model name is at most this many UTF-8 bytes; a longer model is never reported.
    public static let maxModelBytes = 120

    public init(_ raw: String) {
        if raw == "apple" { self = .apple; return }
        let parts = raw.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, !parts[1].isEmpty, !parts[2].isEmpty else { self = .unknown(raw); return }
        switch parts[0] {
        case "local":
            guard let server = ServerKind(rawValue: parts[1]) else { self = .unknown(raw); return }
            self = .local(server: server, model: Self.normalisedModel(parts[2], server: server))
        case "hosted":
            self = .hosted(company: parts[1], model: parts[2])
        default:
            self = .unknown(raw)
        }
    }

    /// A local key with its model name normalised as every key is.
    public static func local(_ server: ServerKind, _ model: String) -> ModelKey {
        .local(server: server, model: normalisedModel(model, server: server))
    }

    /// A bare Ollama name (no tag) gets `:latest`, as Ollama itself reads it, so `qwen3` and `qwen3:latest` are one row.
    public static func normalisedModel(_ model: String, server: ServerKind) -> String {
        guard server == .ollama, !model.isEmpty, !model.contains(":") else { return model }
        return model + ":latest"
    }

    public var raw: String {
        switch self {
        case .apple: "apple"
        case .local(let server, let model): "local|\(server.rawValue)|\(model)"
        case .hosted(let company, let model): "hosted|\(company)|\(model)"
        case .unknown(let raw): raw
        }
    }

    /// Apple's model, local models and Claude's models can be chosen; another company's hosted model is not built, and
    /// an unknown kind never is.
    public var isChoosable: Bool {
        switch self {
        case .apple, .local: true
        case .hosted(let company, _): company == ClaudeModels.company
        case .unknown: false
        }
    }

    /// The model name a row shows ("qwen3:14b"), nil for Apple's model and an unknown key.
    public var model: String? {
        switch self {
        case .local(_, let model), .hosted(_, let model): model
        case .apple, .unknown: nil
        }
    }

    /// Within D4's limits, so it may be reported.
    public var isReportable: Bool {
        raw.utf8.count <= Self.maxKeyBytes && (model?.utf8.count ?? 0) <= Self.maxModelBytes
    }
}

/// One row of the list: a model on a device (D4). Coded as the string `"<device UUID>|<key>"`.
public struct RowRef: Hashable, Sendable, Codable, CustomStringConvertible {
    public var device: UUID
    public var key: ModelKey

    public init(device: UUID, key: ModelKey) { self.device = device; self.key = key }

    /// nil when the string does not start with a device id and a `|`.
    public init?(_ string: String) {
        guard let bar = string.firstIndex(of: "|"), let device = UUID(uuidString: String(string[..<bar])) else { return nil }
        let key = String(string[string.index(after: bar)...])
        guard !key.isEmpty else { return nil }
        self.init(device: device, key: ModelKey(key))
    }

    public var string: String { "\(device.uuidString)|\(key.raw)" }
    public var description: String { string }

    public init(from decoder: any Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let ref = RowRef(s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a row reference"))
        }
        self = ref
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(string)
    }
}

/// A row's status as its device reports it. An unknown code (a newer build's) decodes as nil and reads as not ready.
public enum RowStatus: String, Sendable, Codable, CaseIterable {
    case ready = "r", notRunning = "n", notDownloaded = "d", notLoaded = "l", preparing = "p", aiOff = "a", unavailable = "u"
}

/// What a device reports about its models (`Device.models`, D4, D8, D19, D30).
public struct DeviceReport: Codable, Sendable, Equatable {
    public var v: Int = 1
    /// Automatic summaries are on there.
    public var auto: Bool
    /// The Mac is asleep or quitting, or the handheld is in the background.
    public var away: Bool
    /// The device's label (D19), nil when it reports none.
    public var name: String?
    /// The automatic job it is working on (D30).
    public var job: Job?
    /// At most `ModelRowCodec.maxReportRows`.
    public var rows: [Row]

    public init(auto: Bool, away: Bool = false, name: String? = nil, job: Job? = nil, rows: [Row]) {
        self.auto = auto; self.away = away; self.name = name; self.job = job; self.rows = rows
    }

    public struct Job: Codable, Sendable, Equatable {
        /// The recording.
        public var r: UUID
        /// When the job started, unix seconds.
        public var s: Int64
        public init(r: UUID, s: Int64) { self.r = r; self.s = s }
    }

    public struct Row: Codable, Sendable, Equatable {
        /// `ModelKey.raw`.
        public var k: String
        /// `RowStatus` raw value; an unknown one means not ready.
        public var s: String
        /// First reported, unix seconds.
        public var f: Int64
        /// Ready since, unix seconds (nil while not ready).
        public var rs: Int64?
        /// The provider kind it writes in `by.provider` ("apple", "localServer", "fake").
        public var p: String?
        /// The model id it writes in `by.model` ("apple.core3", "qwen3:14b").
        public var m: String?
        /// Context size, for display only.
        public var ctx: Int?
        /// Supports tools, when known.
        public var t: Bool?

        public init(k: String, s: String, f: Int64, rs: Int64? = nil, p: String? = nil, m: String? = nil, ctx: Int? = nil,
                    t: Bool? = nil) {
            self.k = k; self.s = s; self.f = f; self.rs = rs; self.p = p; self.m = m; self.ctx = ctx; self.t = t
        }

        public var key: ModelKey { ModelKey(k) }
        public var status: RowStatus? { RowStatus(rawValue: s) }
    }

    // Missing values decode as their defaults, so a newer build's report (another `v`, fields this build does not
    // know) still reads.
    private enum CodingKeys: String, CodingKey { case v, auto, away, name, job, rows }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
        away = try c.decodeIfPresent(Bool.self, forKey: .away) ?? false
        name = try c.decodeIfPresent(String.self, forKey: .name)
        job = try? c.decodeIfPresent(Job.self, forKey: .job)
        rows = try c.decodeIfPresent([Row].self, forKey: .rows) ?? []
    }
}

/// This device's copy of the shared choices (`Device.choices`, D1 to D3, D6, D10, D25). Merged on read: for `list` and
/// `prompt` the highest stamp wins the whole part; for `marks`, the highest stamp per row.
public struct SharedChoices: Codable, Sendable, Equatable {
    public var v: Int = 1
    public var list: ListPart?
    /// `RowRef` string → mark, at most `ModelRowCodec.maxMarks`.
    public var marks: [String: Mark]
    public var prompt: PromptPart?

    public init(list: ListPart? = nil, marks: [String: Mark] = [:], prompt: PromptPart? = nil) {
        self.list = list; self.marks = marks; self.prompt = prompt
    }

    /// A Lamport stamp: the higher `rev` wins, a tie is broken by `by.uuidString`. Not a clock. Ordered by
    /// `isBefore`, not `Comparable`: a public `<` on it made existing test expressions too slow to type-check.
    public struct Stamp: Codable, Sendable, Hashable {
        public var rev: Int64
        public var by: UUID
        public init(rev: Int64, by: UUID) { self.rev = rev; self.by = by }
        /// This stamp loses to `other`.
        public func isBefore(_ other: Stamp) -> Bool {
            rev != other.rev ? rev < other.rev : by.uuidString < other.by.uuidString
        }
    }

    public struct ListPart: Codable, Sendable, Equatable {
        public var rev: Int64
        public var by: UUID
        /// `RowRef` strings, at most `ModelRowCodec.maxListRows`.
        public var rows: [String]
        /// D10: 0 to `ModelRowCodec.maxWaitMinutes`.
        public var waitMin: Int
        public init(rev: Int64, by: UUID, rows: [String], waitMin: Int = 0) {
            self.rev = rev; self.by = by; self.rows = rows; self.waitMin = waitMin
        }
        public var stamp: Stamp { Stamp(rev: rev, by: by) }

        private enum CodingKeys: String, CodingKey { case rev, by, rows, waitMin }
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rev = try c.decode(Int64.self, forKey: .rev)
            by = try c.decode(UUID.self, forKey: .by)
            rows = try c.decodeIfPresent([String].self, forKey: .rows) ?? []
            waitMin = min(max(try c.decodeIfPresent(Int.self, forKey: .waitMin) ?? 0, 0), ModelRowCodec.maxWaitMinutes)
        }
    }

    public struct Mark: Codable, Sendable, Equatable {
        public var rev: Int64
        public var by: UUID
        /// The row is removed (Remove), or brought back (Add, false).
        public var gone: Bool
        public init(rev: Int64, by: UUID, gone: Bool) { self.rev = rev; self.by = by; self.gone = gone }
        public var stamp: Stamp { Stamp(rev: rev, by: by) }
    }

    public struct PromptPart: Codable, Sendable, Equatable {
        public var rev: Int64
        public var by: UUID
        /// nil means the default prompt.
        public var text: String?
        public init(rev: Int64, by: UUID, text: String?) { self.rev = rev; self.by = by; self.text = text }
        public var stamp: Stamp { Stamp(rev: rev, by: by) }
    }

    private enum CodingKeys: String, CodingKey { case v, list, marks, prompt }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        list = try c.decodeIfPresent(ListPart.self, forKey: .list)
        marks = try c.decodeIfPresent([String: Mark].self, forKey: .marks) ?? [:]
        prompt = try c.decodeIfPresent(PromptPart.self, forKey: .prompt)
    }

    /// The highest `rev` in any part, 0 when there is none (D2: an edit writes this + 1).
    public var maxRev: Int64 {
        max(list?.rev ?? 0, prompt?.rev ?? 0, marks.values.map(\.rev).max() ?? 0)
    }

    /// Nothing in it: no list, no marks, no prompt.
    public var isEmpty: Bool { list == nil && marks.isEmpty && prompt == nil }
}

/// Encodes and decodes the two fields, with the limits of D28. Encoding uses sorted keys, so the same value always
/// gives the same bytes (and the same sync hash). Decoding never throws: a bad payload reads as nil. Nothing is ever cut
/// to fit: a value over a limit does not encode, and an edit that cannot be made to fit is refused (`fit`).
public enum ModelRowCodec {
    public static let maxReportRows = 32
    public static let maxReportBytes = 12 * 1024
    public static let maxListRows = 96
    public static let maxMarks = 128
    public static let maxPromptCharacters = 1000
    public static let maxPromptBytes = 4 * 1024
    public static let maxChoicesBytes = 64 * 1024
    public static let maxWaitMinutes = 1440

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    /// The report's bytes, nil when it is over a limit (more than 32 rows, a key or model too long, or over 12 KB).
    public static func encode(_ report: DeviceReport) -> Data? {
        guard report.rows.count <= maxReportRows,
              report.rows.allSatisfy({ ModelKey($0.k).isReportable && $0.k.utf8.count <= ModelKey.maxKeyBytes }),
              let data = try? encoder().encode(report), data.count <= maxReportBytes else { return nil }
        return data
    }

    /// The choices' bytes, nil when they are over a limit (`fits`).
    public static func encode(_ choices: SharedChoices) -> Data? {
        guard withinCounts(choices), let data = try? encoder().encode(choices), data.count <= maxChoicesBytes else { return nil }
        return data
    }

    public static func decodeReport(_ data: Data?) -> DeviceReport? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(DeviceReport.self, from: data)
    }

    public static func decodeChoices(_ data: Data?) -> SharedChoices? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(SharedChoices.self, from: data)
    }

    /// The counted limits: list rows, marks, and the prompt's characters and bytes.
    static func withinCounts(_ c: SharedChoices) -> Bool {
        guard (c.list?.rows.count ?? 0) <= maxListRows, c.marks.count <= maxMarks else { return false }
        if let text = c.prompt?.text, text.count > maxPromptCharacters || text.utf8.count > maxPromptBytes { return false }
        return true
    }

    /// The choices within every limit of D28, or nil (the edit is refused: "Your model list is full."). Only marks are
    /// ever trimmed, oldest stamp first, and only those `trimmable` allows (D28: a mark whose device is not counted or
    /// has not been seen for 30 days, and whose row is not still reported). A `rows` entry or the prompt is never
    /// dropped.
    public static func fit(_ choices: SharedChoices, trimmable: (String) -> Bool) -> SharedChoices? {
        var c = choices
        func fits() -> Bool { encode(c) != nil }
        if fits() { return c }
        guard (c.list?.rows.count ?? 0) <= maxListRows else { return nil }
        if let text = c.prompt?.text, text.count > maxPromptCharacters || text.utf8.count > maxPromptBytes { return nil }
        let candidates = c.marks.filter { trimmable($0.key) }
            .sorted { $0.value.stamp != $1.value.stamp ? $0.value.stamp.isBefore($1.value.stamp) : $0.key < $1.key }
        for (ref, _) in candidates {
            c.marks[ref] = nil
            if fits() { return c }
        }
        return nil
    }
}
