import Foundation

// The seam between the model list and the models on model servers on this Mac (`model-providers.md`, blueprint §5).
// No network code: the real source (`LocalModelHub`, in `TranscribeLocalModel`) looks at the servers, the fake one
// (`FakeLocalModelSource`, in TranscribeFakes) is scripted. TranscribeKit reads only these protocols, so nothing in its
// `Summaries/` folder can open a connection.

/// One model on a model server on this Mac, as the source last saw it.
public struct LocalRow: Sendable, Equatable {
    /// `.local(server:model:)`; the server kind is the one the source remembers for the address (D22).
    public var key: ModelKey
    public var status: RowStatus
    /// The model as the server names it.
    public var displayName: String
    /// The model's context size in tokens, when the server says.
    public var contextSize: Int?
    /// Whether the model takes tools, when known.
    public var supportsTools: Bool?

    public init(key: ModelKey, status: RowStatus, displayName: String, contextSize: Int? = nil,
                supportsTools: Bool? = nil) {
        self.key = key; self.status = status; self.displayName = displayName
        self.contextSize = contextSize; self.supportsTools = supportsTools
    }
}

/// The models on the model servers on this Mac. Read on the main actor; it never waits for the network when asked
/// (every answer comes from its last look).
@MainActor public protocol LocalModelSource: AnyObject {
    /// The models found and added by themselves (D21), in the order they were found.
    var rows: [LocalRow] { get }
    /// Models found but not added by themselves (`mlx_lm.server`, D21): offered under Add Model.
    var offered: [ModelKey] { get }
    /// The provider of one model, nil when the source has none for that key.
    func provider(for key: ModelKey) -> (any LanguageProviding)?
    /// Called on the main actor whenever `rows`, `offered` or a row's status may have changed. One handler; a new one
    /// replaces the old.
    func setOnChange(_ handler: @escaping @MainActor () -> Void)
    /// The kind of server a key's model runs on, nil when the key is not one of this source's.
    func serverKind(of key: ModelKey) -> ServerKind?
    /// Looks at the servers of one kind now (after their app was opened, D23).
    func lookNow(_ kind: ServerKind)
    /// Offered models (`offered`) the user added to the list: rows from then on (D21). The model list sets it.
    var chosenOffered: Set<ModelKey> { get set }
}

/// Opens the app of a model server (Ollama.app, LM Studio) when a job needs it (D23). The real one is in the Mac app,
/// the fake one in TranscribeFakes. It never runs a command-line program and never quits an app.
public protocol ServerAppOpening: Sendable {
    /// The server's app is installed on this Mac.
    func isInstalled(_ kind: ServerKind) -> Bool
    /// The server's app is running.
    func isRunning(_ kind: ServerKind) -> Bool
    /// Opens the server's app without bringing it to the front.
    func open(_ kind: ServerKind)
}

/// A source that also watches server addresses the user types (Settings → Summaries → "Add a Server Address…", the Mac
/// only). The real source keeps them in this Mac's settings, never synced.
@MainActor public protocol LocalServerAddressBook: AnyObject {
    /// Adds a typed address and looks at it. Throws `LanguageError.unavailable(.addressRefused)` for an address that is
    /// not on this Mac's loopback; an address already watched adds nothing.
    func addAddress(_ typed: String) throws
}
