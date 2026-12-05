import Foundation
import Observation
import TranscribeCore

@MainActor @Observable
public final class ProcessingMonitor {
    public private(set) var snapshots: [UUID: ProcessingSnapshot] = [:]
    /// Last job that reached .finished; AutoCopyObserver watches it.
    public private(set) var lastFinished: ProcessingSnapshot?
    /// Called when a recording's job becomes `.finished` or `.failed` (it was not already), after the snapshot is
    /// stored: the summary jobs start then (`summaries-engine.md` "Triggers").
    @ObservationIgnored public var onSettled: (@MainActor (UUID) -> Void)?
    public init() {}
    public func snapshot(for id: UUID) -> ProcessingSnapshot? { snapshots[id] }
    /// A job is queued or running. A finished or failed job's snapshot stays for the views, so `snapshots` is not
    /// empty again after the first job of a launch; this is what "processing runs" means.
    public var isProcessing: Bool {
        snapshots.values.contains { snapshot in
            switch snapshot.phase {
            case .queued, .running: true
            case .finished, .failed: false
            }
        }
    }
    public func update(_ snapshot: ProcessingSnapshot) {
        let wasSettled = snapshots[snapshot.recordingID].map { Self.isSettled($0.phase) } ?? false
        snapshots[snapshot.recordingID] = snapshot
        if case .finished = snapshot.phase { lastFinished = snapshot }
        if Self.isSettled(snapshot.phase), !wasSettled { onSettled?(snapshot.recordingID) }
    }

    private static func isSettled(_ phase: ProcessingPhase) -> Bool {
        switch phase {
        case .finished, .failed: true
        case .queued, .running: false
        }
    }
    public func clear(_ id: UUID) { snapshots[id] = nil }
}
