import Foundation
import Testing
import TranscribeCore

/// The model list's synced values (`model-providers.md`, blueprint §2.1, D4, D28): row keys and references, the
/// report and choices JSON (sorted keys, tolerant decoding), and the limits, where a value over a limit is refused,
/// never cut, and only marks D28 allows are trimmed.
@Suite("Model row codec")
struct ModelRowCodecTests {
    static let mac = UUID(uuidString: "A0000000-0000-4000-8000-000000000001")!
    static let phone = UUID(uuidString: "B0000000-0000-4000-8000-000000000002")!

    // MARK: Keys and references

    @Test func keysParseAndPrint() {
        #expect(ModelKey("apple") == .apple)
        #expect(ModelKey("local|ollama|qwen3:14b") == .local(server: .ollama, model: "qwen3:14b"))
        #expect(ModelKey("local|lmstudio|qwen/qwen3-8b") == .local(server: .lmstudio, model: "qwen/qwen3-8b"))
        #expect(ModelKey("hosted|anthropic|claude") == .hosted(company: "anthropic", model: "claude"))
        // A model name may hold a bar; only the first two separate.
        #expect(ModelKey("local|other|a|b") == .local(server: .other, model: "a|b"))
        for raw in ["apple", "local|ollama|qwen3:14b", "local|mlx|mlx-community/Qwen3-8B-4bit", "hosted|openai|gpt"] {
            #expect(ModelKey(raw).raw == raw)
        }
        // A kind or server this build does not know is kept as it is, never chosen.
        for raw in ["wasm|x|y", "local|vllm|m", "local|ollama|", "local||m", "Apple", "", "remote"] {
            #expect(ModelKey(raw) == .unknown(raw))
            #expect(ModelKey(raw).raw == raw)
        }
        #expect(ModelKey.apple.isChoosable && ModelKey("local|llamacpp|m").isChoosable)
        // Claude with the user's own key is built (`claude-summaries.md`); another company's hosted model is not.
        #expect(ModelKey("hosted|anthropic|claude").isChoosable)
        #expect(!ModelKey("hosted|openai|gpt").isChoosable && !ModelKey("wasm|x|y").isChoosable)
    }

    @Test func aBareOllamaNameGetsLatest() {
        #expect(ModelKey("local|ollama|qwen3") == ModelKey("local|ollama|qwen3:latest"))
        #expect(ModelKey("local|ollama|qwen3").raw == "local|ollama|qwen3:latest")
        #expect(ModelKey.local(.ollama, "gemma3").raw == "local|ollama|gemma3:latest")
        #expect(ModelKey.local(.ollama, "hf.co/u/r:Q4").raw == "local|ollama|hf.co/u/r:Q4")
        // Only Ollama's names: another server's id is its own.
        #expect(ModelKey.local(.lmstudio, "qwen3").raw == "local|lmstudio|qwen3")
        #expect(ModelKey.local(.mlx, "qwen3").raw == "local|mlx|qwen3")
    }

    @Test func rowReferences() throws {
        let ref = RowRef(device: Self.mac, key: .local(.ollama, "qwen3:14b"))
        #expect(ref.string == "A0000000-0000-4000-8000-000000000001|local|ollama|qwen3:14b")
        #expect(RowRef(ref.string) == ref)
        // A lower-case id, or a bare Ollama name, reads as the same row.
        #expect(RowRef("a0000000-0000-4000-8000-000000000001|local|ollama|qwen3:14b") == ref)
        #expect(RowRef("\(Self.mac.uuidString)|local|ollama|qwen3")?.string == "\(Self.mac.uuidString)|local|ollama|qwen3:latest")
        for bad in ["", "apple", "not-a-uuid|apple", "\(Self.mac.uuidString)|", "\(Self.mac.uuidString)"] {
            #expect(RowRef(bad) == nil, "\(bad)")
        }
        // Coded as one string.
        let data = try JSONEncoder().encode([ref])
        #expect(String(decoding: data, as: UTF8.self) == "[\"\(ref.string)\"]")
        #expect(try JSONDecoder().decode([RowRef].self, from: data) == [ref])
    }

    @Test func lengthLimitsOfAKey() {
        let model120 = String(repeating: "m", count: 120), model121 = String(repeating: "m", count: 121)
        #expect(ModelKey.local(.lmstudio, model120).isReportable)
        #expect(!ModelKey.local(.lmstudio, model121).isReportable)
        // Multi-byte characters count in UTF-8 bytes.
        #expect(!ModelKey.local(.lmstudio, String(repeating: "é", count: 61)).isReportable)
        #expect(!ModelKey(String(repeating: "x", count: 161)).isReportable)
        #expect(ModelKey(String(repeating: "x", count: 160)).isReportable)
    }

    // MARK: The report

    static func row(_ k: String, _ s: RowStatus = .ready, f: Int64 = 100) -> DeviceReport.Row {
        DeviceReport.Row(k: k, s: s.rawValue, f: f)
    }

    @Test func aReportEncodesWithSortedKeysAndLeavesNilsOut() throws {
        let report = DeviceReport(auto: true, away: false, name: "MacBook Pro", job: .init(r: Self.phone, s: 7),
                                  rows: [DeviceReport.Row(k: "local|ollama|qwen3:14b", s: "r", f: 5, rs: 6, p: "localServer",
                                                          m: "qwen3:14b", ctx: 8192, t: true),
                                         Self.row("apple", .aiOff, f: 4)])
        let data = try #require(ModelRowCodec.encode(report))
        #expect(String(decoding: data, as: UTF8.self) == #"{"auto":true,"away":false,"job":{"r":"B0000000-0000-4000-8000-000000000002","s":7},"name":"MacBook Pro","rows":[{"ctx":8192,"f":5,"k":"local|ollama|qwen3:14b","m":"qwen3:14b","p":"localServer","rs":6,"s":"r","t":true},{"f":4,"k":"apple","s":"a"}],"v":1}"#)
        #expect(ModelRowCodec.decodeReport(data) == report)
        // The same value always gives the same bytes.
        #expect(ModelRowCodec.encode(report) == data)
    }

    @Test func anUnknownStatusOrVersionStillReads() throws {
        let newer = Data(#"{"v":2,"auto":true,"away":false,"future":[1,2],"rows":[{"k":"apple","s":"z","f":1,"x":true},{"k":"wasm|x|y","s":"r","f":2}]}"#.utf8)
        let report = try #require(ModelRowCodec.decodeReport(newer))
        #expect(report.v == 2 && report.auto && report.rows.count == 2)
        #expect(report.rows[0].status == nil)                 // unknown: not ready
        #expect(report.rows[1].key == .unknown("wasm|x|y") && report.rows[1].status == .ready)
        // Missing values read as their defaults.
        let bare = try #require(ModelRowCodec.decodeReport(Data(#"{"rows":[]}"#.utf8)))
        #expect(bare == DeviceReport(auto: false, rows: []))
        // A bad payload reads as nil, never throws.
        for bad in ["", "null", "[]", "{\"rows\":3}", "{\"rows\":[{\"s\":\"r\"}]}", "not json"] {
            #expect(ModelRowCodec.decodeReport(Data(bad.utf8)) == nil, "\(bad)")
        }
        #expect(ModelRowCodec.decodeReport(nil) == nil)
        #expect(ModelRowCodec.decodeChoices(Data("{\"marks\":5}".utf8)) == nil)
    }

    @Test func aReportOverItsLimitsDoesNotEncode() {
        let rows32 = (0..<32).map { Self.row("local|llamacpp|m\($0)") }
        #expect(ModelRowCodec.encode(DeviceReport(auto: true, rows: rows32)) != nil)
        #expect(ModelRowCodec.encode(DeviceReport(auto: true, rows: rows32 + [Self.row("apple")])) == nil)
        #expect(ModelRowCodec.encode(DeviceReport(auto: true, rows: [Self.row("local|lmstudio|" + String(repeating: "m", count: 121))])) == nil)
        // 12 KB in all: 32 rows with the longest model names and every value set fit (about 11 KB); a long name on top
        // does not.
        let long = (0..<32).map { i in
            DeviceReport.Row(k: "local|lmstudio|" + String(repeating: "m", count: 117) + String(format: "%03d", i), s: "r",
                             f: 1_765_000_000, rs: 1_765_000_000, p: "localServer",
                             m: String(repeating: "m", count: 117) + String(format: "%03d", i), ctx: 131_072, t: true)
        }
        #expect(ModelRowCodec.encode(DeviceReport(auto: true, rows: long)) != nil)
        #expect(ModelRowCodec.encode(DeviceReport(auto: true, name: String(repeating: "n", count: 1500), rows: long)) == nil)
    }

    // MARK: The choices

    static func ref(_ i: Int, device: UUID = phone) -> String {
        RowRef(device: device, key: .local(.lmstudio, String(format: "model-%03d-", i) + String(repeating: "x", count: 100))).string
    }

    /// The fullest choices D28 allows: 96 long rows, 128 marks of long rows, a 1,000-character prompt.
    static func fullest() -> SharedChoices {
        let by = Self.mac
        let marks = Dictionary(uniqueKeysWithValues: (0..<128).map { (ref($0 + 1000), SharedChoices.Mark(rev: Int64($0 + 1), by: by, gone: true)) })
        return SharedChoices(list: .init(rev: 500, by: by, rows: (0..<96).map { ref($0) }, waitMin: 1440), marks: marks,
                             prompt: .init(rev: 501, by: by, text: String(repeating: "Write it plainly. ", count: 55).prefix(1000).description))
    }

    @Test func theFullestChoicesFitInsideTheFieldCap() throws {
        let c = Self.fullest()
        let data = try #require(ModelRowCodec.encode(c))
        #expect(data.count <= ModelRowCodec.maxChoicesBytes)
        #expect(ModelRowCodec.decodeChoices(data) == c)
        #expect(ModelRowCodec.fit(c) { _ in false } == c)   // nothing trimmed when it fits
    }

    @Test func choicesEncodeWithSortedKeys() throws {
        let by = Self.mac
        let c = SharedChoices(list: .init(rev: 2, by: by, rows: ["\(by.uuidString)|apple"], waitMin: 5),
                              marks: ["\(by.uuidString)|local|ollama|qwen3:14b": .init(rev: 3, by: by, gone: true)],
                              prompt: .init(rev: 1, by: by, text: nil))
        let data = try #require(ModelRowCodec.encode(c))
        let id = by.uuidString
        #expect(String(decoding: data, as: UTF8.self) == #"{"list":{"by":"\#(id)","rev":2,"rows":["\#(id)|apple"],"waitMin":5},"marks":{"\#(id)|local|ollama|qwen3:14b":{"by":"\#(id)","gone":true,"rev":3}},"prompt":{"by":"\#(id)","rev":1},"v":1}"#)
        #expect(c.maxRev == 3)
        // A wait outside 0…1,440 reads clamped.
        let odd = try #require(ModelRowCodec.decodeChoices(Data(#"{"list":{"by":"\#(id)","rev":1,"rows":[],"waitMin":5000},"marks":{}}"#.utf8)))
        #expect(odd.list?.waitMin == 1440)
    }

    @Test func overTheCapMarksAreTrimmedOldestFirstAndOnlyWhereAllowed() throws {
        var c = Self.fullest()
        // A 129th mark, the newest: one must go.
        let newest = Self.ref(5000)
        c.marks[newest] = .init(rev: 999, by: Self.mac, gone: true)
        #expect(ModelRowCodec.encode(c) == nil)
        // Every mark may go: the oldest (rev 1) goes, nothing else.
        let trimmed = try #require(ModelRowCodec.fit(c) { _ in true })
        #expect(trimmed.marks.count == 128 && trimmed.marks[Self.ref(1000)] == nil && trimmed.marks[newest] != nil)
        #expect(trimmed.list == c.list && trimmed.prompt == c.prompt)
        // Only some may go (the others' devices are counted, or their rows still reported): the oldest of those.
        let allowed: Set<String> = [Self.ref(1050), Self.ref(1060)]
        let partly = try #require(ModelRowCodec.fit(c) { allowed.contains($0) })
        #expect(partly.marks[Self.ref(1050)] == nil && partly.marks[Self.ref(1060)] != nil && partly.marks[Self.ref(1000)] != nil)
        // None may go: the edit is refused, never cut.
        #expect(ModelRowCodec.fit(c) { _ in false } == nil)
    }

    @Test func anEditOverAListOrPromptLimitIsRefusedNotTruncated() {
        var rows = Self.fullest()
        rows.list?.rows.append(Self.ref(96))   // 97 rows
        #expect(ModelRowCodec.encode(rows) == nil)
        #expect(ModelRowCodec.fit(rows) { _ in true } == nil)   // trimming marks never drops a row

        var prompt = Self.fullest()
        prompt.prompt?.text = String(repeating: "a", count: 1001)
        #expect(ModelRowCodec.fit(prompt) { _ in true } == nil)
        prompt.prompt?.text = String(repeating: "語", count: 1000)   // 1,000 characters, but 3,000 bytes: allowed
        #expect(ModelRowCodec.fit(prompt) { _ in true } != nil)
        prompt.prompt?.text = String(repeating: "😀", count: 1000)   // 4,000 bytes: allowed
        #expect(ModelRowCodec.encode(SharedChoices(prompt: prompt.prompt)) != nil)
        let over = SharedChoices(prompt: .init(rev: 1, by: Self.mac, text: String(repeating: "😀", count: 999) + "語語"))
        #expect(ModelRowCodec.encode(over) == nil)   // 1,001 characters
    }
}
