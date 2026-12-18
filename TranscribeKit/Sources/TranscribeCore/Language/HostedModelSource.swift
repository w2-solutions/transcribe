import Foundation

// The seam between the model list and Claude, Anthropic's hosted models reached with the user's own API key
// (`claude-summaries.md`). No network code: the real source (`ClaudeHub`, in `TranscribeClaudeAPI`) talks to
// api.anthropic.com, the fake one (`FakeHostedModelSource`, in TranscribeFakes) is scripted. TranscribeKit reads only
// these protocols, so nothing in its `Summaries/` folder can open a connection.

/// Claude's models as Transcribe names and offers them. Pure.
public enum ClaudeModels {
    /// The company part of a Claude key: `hosted|anthropic|<model>`.
    public static let company = "anthropic"
    /// The model a summary row starts with (Liam, 2026-12-18).
    public static let summaryDefault = "claude-opus-5-5"
    /// The model for tags and spaces (Liam, 2026-12-18): a short job that needs no larger model.
    public static let smallJobsDefault = "claude-haiku-5-5"
    /// Offered before the key's own model list has been read, or when it cannot be: the current models, most capable
    /// for its price first. Ids are exactly as Anthropic writes them, never with a date.
    public static let known: [String] = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5-2", "claude-haiku-5-5"]

    /// The key of one of Claude's models.
    public static func key(_ model: String) -> ModelKey { .hosted(company: company, model: model) }

    /// The key is one of Claude's models.
    public static func isClaude(_ key: ModelKey) -> Bool {
        if case .hosted(let c, _) = key { return c == company }
        return false
    }

    /// The model's name as the list shows it: "claude-opus-5-5" reads "Claude Opus 5.5", "claude-haiku-4-5" reads
    /// "Claude Haiku 4.5", "claude-fable-5" reads "Claude Fable 5". An id of another shape is shown as it is.
    public static func displayName(_ model: String) -> String {
        let parts = model.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude", let family = parts[1].first, family.isLetter,
              parts[2...].allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }), parts.count <= 4 else { return model }
        let name = parts[1].prefix(1).uppercased() + parts[1].dropFirst()
        return "Claude \(name) \(parts[2...].joined(separator: "."))"
    }
}

/// Where the user's Claude API key stands on this device.
public enum HostedKeyState: String, Sendable, Equatable {
    /// No key here (none saved, or the iCloud Keychain has not brought it yet).
    case none
    /// A key is being checked with Anthropic.
    case checking
    /// Anthropic accepted the key the last time it was used.
    case valid
    /// Anthropic refused the key (revoked, mistyped): every Claude row is unavailable until it is changed.
    case rejected
    /// The key's organization has no credit left (the plan's monthly credit is spent, and nothing was bought): Claude
    /// rows are unavailable until the credit comes back.
    case outOfCredit
}

/// One Claude model the key can use, as Add Model offers it.
public struct HostedModelOption: Sendable, Equatable, Identifiable {
    /// Anthropic's model id ("claude-opus-5-5").
    public var model: String
    /// "Claude Opus 5.5".
    public var displayName: String
    public var id: String { model }

    public init(model: String, displayName: String? = nil) {
        self.model = model
        self.displayName = displayName ?? ClaudeModels.displayName(model)
    }

    public var key: ModelKey { ClaudeModels.key(model) }
}

/// Why a key could not be saved (`HostedModelSource.saveKey`).
public enum HostedKeyError: Error, Sendable, Equatable {
    /// Empty, or not the shape of an Anthropic API key.
    case malformed
    /// Anthropic refused it.
    case rejected
    /// Anthropic could not be reached to check it.
    case offline
    /// It was accepted but could not be kept in the Keychain.
    case couldNotSave
}

/// Claude's models on this device. Read on the main actor; it never waits for the network when asked (every answer
/// comes from what it last learnt).
@MainActor public protocol HostedModelSource: AnyObject {
    var keyState: HostedKeyState { get }
    /// The last four characters of the saved key, for Settings ("…a1B2"), nil with no key.
    var keyHint: String? { get }
    /// The chosen models (`chosen`), one row each, in the order of `offered` then by id.
    var rows: [LocalRow] { get }
    /// The models the key can use, for Add Model: Anthropic's list once read, else `ClaudeModels.known`.
    var offered: [HostedModelOption] { get }
    /// The Claude models this device's list holds: rows from then on. The model list sets it.
    var chosen: Set<ModelKey> { get set }
    /// The provider of a chosen model, nil for any other key or with no key.
    func provider(for key: ModelKey) -> (any LanguageProviding)?
    /// A provider for any of Claude's models, chosen or not, while a key is here and not refused: the model for tags and
    /// spaces (`settings.smallJobsModel`), which the user picks on its own.
    func anyModelProvider(model: String) -> (any LanguageProviding)?
    /// Called on the main actor whenever the key, `rows`, `offered` or a row's status may have changed. One handler;
    /// a new one replaces the old.
    func setOnChange(_ handler: @escaping @MainActor () -> Void)
    /// Checks the key with Anthropic and keeps it in the iCloud Keychain, so the user's other devices get it too.
    func saveKey(_ key: String) async throws(HostedKeyError)
    /// Deletes the key here and, through the iCloud Keychain, on every device.
    func removeKey()
    /// Reads the Keychain again (a key that synced in) and, with a key, Anthropic's model list.
    func refresh()
}
