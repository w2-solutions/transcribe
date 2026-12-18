import Foundation
import Observation
import TranscribeCore

/// One Sort Into Spaces run (`spaces.md` "Sort into spaces", `SpaceSort`): reads the library, suggests people's spaces,
/// files what the person rule can, then asks the summary model list, in its order, about each recording left; then waits
/// for the user's review. Nothing is written until `apply()`.
///
/// The models are this device's ready rows of the summary list in list order (`ModelRanking.readyOwnInOrder`). A call
/// that fails because the model can't run (unavailable, rate limited, timed out, any error not about the text) moves to
/// the next model and asks again; one that fails because of the text (refused, too long, language) leaves that recording
/// where it is. With no model left, the rest stay in No space.
@MainActor @Observable
public final class SpaceSortJob {
    /// A model the job may ask, in list order: the name the list shows, and how to make its generator.
    public struct Model {
        public var name: String
        public var make: @MainActor () throws -> any TextGenerating
        public init(name: String, make: @escaping @MainActor () throws -> any TextGenerating) {
            self.name = name; self.make = make
        }
    }

    public enum Phase: Equatable, Sendable {
        /// Before Sort: the spaces step.
        case ready
        /// Reading recordings with a model: `done` of `total`, with the model asked now.
        case working(done: Int, total: Int, model: String?)
        /// The picks are shown for review.
        case review
        /// Applied (or nothing to apply).
        case finished
    }

    public private(set) var phase: Phase = .ready
    public private(set) var spaces: [SpaceItem] = []
    public private(set) var people: [SpaceSort.PersonPick] = []
    public private(set) var recordings: [SpaceSort.RecordingPick] = []
    /// Picks the user left out in the review.
    public private(set) var excludedPeople: Set<UUID> = []
    public private(set) var excludedRecordings: Set<UUID> = []
    /// Names of the saved people, for the reason lines.
    public private(set) var personNames: [UUID: String] = [:]
    /// The models that read at least one recording, in the order they were asked.
    public private(set) var modelsUsed: [String] = []
    /// Recordings were left for the model and no model could run.
    public private(set) var noModel = false
    /// How many recordings and people are in no space before the sort (the first step's line).
    public private(set) var backlogRecordings = 0
    public private(set) var backlogPeople = 0
    /// Candidates that end the run in no space.
    public var staysCount: Int { max(0, candidateCount - recordings.count) }

    private var candidateCount = 0
    private var task: Task<Void, Never>?
    private let store: LibraryStore
    private let models: @MainActor () -> [Model]

    /// - Parameter models: this device's ready summary models in list order, asked when the model step starts.
    public init(store: LibraryStore, models: @escaping @MainActor () -> [Model]) {
        self.store = store
        self.models = models
        refreshBacklog()
    }

    /// Reads the spaces and how much is in none (the first step shows them; call again after editing the spaces).
    public func refreshBacklog() {
        guard let inputs = try? store.spaceSortInputs() else { return }
        spaces = inputs.spaces
        backlogRecordings = SpaceSort.candidates(inputs.recordings).count
        backlogPeople = inputs.people.filter { !$0.isMe && $0.spaceIDs.isEmpty }.count
    }

    /// Whether Sort can start: there is a space and something in no space.
    public var canStart: Bool { !spaces.isEmpty && (backlogRecordings > 0 || backlogPeople > 0) }

    // MARK: Running

    /// Starts the sort; returns when it has reached the review (or was stopped).
    public func start() async {
        guard phase == .ready || phase == .finished else { return }
        guard let inputs = try? store.spaceSortInputs(), !inputs.spaces.isEmpty else {
            phase = .finished
            return
        }
        spaces = inputs.spaces
        personNames = Dictionary(inputs.people.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        people = SpaceSort.suggestPeople(inputs.people, recordings: inputs.recordings, spaces: inputs.spaces)
        let (byPeople, left) = SpaceSort.planByPeople(inputs.recordings, spaces: inputs.spaces, people: people)
        recordings = byPeople
        candidateCount = byPeople.count + left.count
        excludedPeople = []
        excludedRecordings = []
        modelsUsed = []
        noModel = false
        phase = .working(done: 0, total: left.count, model: nil)
        let work = Task { [self] in await readWithModels(left) }
        task = work
        await work.value
        task = nil
        phase = .review
    }

    /// Stops the model step; what was read so far goes to the review.
    public func stop() {
        task?.cancel()
    }

    private func readWithModels(_ left: [SpaceSort.Recording]) async {
        guard !left.isEmpty else { return }
        let names = spaces.map(\.name)
        var queue = models()
        var generator: (any TextGenerating)?
        var current: String?
        for (i, r) in left.enumerated() {
            if Task.isCancelled { return }
            guard let text = try? store.spaceSortText(recordingID: r.id) else { continue }
            var answered = false
            while !answered {
                guard let asked = generator else {
                    guard !queue.isEmpty else {
                        noModel = modelsUsed.isEmpty
                        return
                    }
                    let next = queue.removeFirst()
                    generator = try? next.make()
                    current = generator == nil ? nil : next.name
                    continue
                }
                phase = .working(done: i, total: left.count, model: current)
                do {
                    let name = try await SpaceSuggester.suggest(text: text, spaceNames: names, generator: asked)
                    answered = true
                    if let current, !modelsUsed.contains(current) { modelsUsed.append(current) }
                    if let name, let space = spaces.first(where: { $0.name == name }) {
                        recordings.append(SpaceSort.RecordingPick(id: r.id, title: r.title, createdAt: r.createdAt,
                                                                  spaceID: space.id, source: .model))
                    }
                } catch {
                    if Task.isCancelled { return }
                    if Self.isAboutTheText(error) {
                        answered = true   // this recording stays; the model is fine
                    } else {
                        generator = nil   // this model can't run: the next one asks again
                    }
                }
            }
        }
    }

    /// Errors that are about the recording's text, not the model: the recording stays, the model goes on.
    nonisolated static func isAboutTheText(_ error: Error) -> Bool {
        switch error as? LanguageError {
        case .guardrail, .refusal, .contextExceeded, .unsupportedLanguage, .repetition, .decoding: true
        default: false
        }
    }

    // MARK: The review

    /// The review's groups (`SpaceSort.groups`), every pick included; the view draws the left-out ones unticked.
    public var groups: [SpaceSort.Group] {
        SpaceSort.groups(people: people, recordings: recordings, spaces: spaces)
    }

    public func isIncluded(person id: UUID) -> Bool { !excludedPeople.contains(id) }
    public func isIncluded(recording id: UUID) -> Bool { !excludedRecordings.contains(id) }

    /// Ticks or unticks a person. Unticking one also unticks the recordings filed only because of them; ticking them
    /// again ticks those back.
    public func setIncluded(person id: UUID, _ on: Bool) {
        if on { excludedPeople.remove(id) } else { excludedPeople.insert(id) }
        for pick in recordings where pick.source == .person(id) {
            if on { excludedRecordings.remove(pick.id) } else { excludedRecordings.insert(pick.id) }
        }
    }

    public func setIncluded(recording id: UUID, _ on: Bool) {
        if on { excludedRecordings.remove(id) } else { excludedRecordings.insert(id) }
    }

    /// The ticked picks.
    public var chosenPeople: [SpaceSort.PersonPick] { people.filter { !excludedPeople.contains($0.id) } }
    public var chosenRecordings: [SpaceSort.RecordingPick] { recordings.filter { !excludedRecordings.contains($0.id) } }

    /// Writes the ticked picks (`LibraryStore.applySpaceSort`). Returns what Undo needs.
    public func apply() throws -> SpaceSortUndo {
        let undo = try store.applySpaceSort(people: chosenPeople, recordings: chosenRecordings)
        phase = .finished
        return undo
    }
}
