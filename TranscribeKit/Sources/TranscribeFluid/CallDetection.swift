#if os(macOS)
import Foundation

/// One Core Audio client process as the call rule sees it: whether it runs input IO (records) and output IO (plays)
/// now. The bundle id is nil when Core Audio reports none (daemons such as historicalaudiod) or it was not read.
struct AudioProcessState: Equatable, Sendable {
    var pid: pid_t
    var bundleID: String?
    var runsInput: Bool
    var runsOutput: Bool
}

/// A call starting or ending in one process (the bundle id it had when last read).
enum CallEvent: Equatable, Sendable {
    case started(bundleID: String?, pid: pid_t)
    case ended(bundleID: String?, pid: pid_t)
}

/// When another app on this Mac is in a call (detection only, 2026-12-01; pure, `CallDetectionTests`). A call is one
/// process that records and plays at once: it starts once that process has run input and output IO together for
/// `startDwell`, and ends once its input has been stopped (or the process gone) for `endDwell`. Transcribe never counts,
/// by pid or by bundle id (its always-on listening and dictation hold the microphone, and a second copy may run).
/// Each process is judged on its own.
///
/// Limits, not solved: a voice memo or video editor that records while it plays, a screen recorder with the
/// microphone on, another dictation tool with sound, and system daemons that hold the microphone (corespeechd for
/// "Hey Siri", historicalaudiod) all count once they play too; a call app whose recording and playing run in two
/// processes is missed; a browser call carries its helper's bundle id (`com.google.Chrome.helper`), and a tool started
/// from another app may carry that app's id.
struct CallRule {
    /// Input and output running together this long in one process starts a call.
    static let startDwell: TimeInterval = 3
    /// A call's input stopped this long ends it.
    static let endDwell: TimeInterval = 5
    /// During a call the watcher reads again this often, since the running flags themselves send no notice.
    static let inCallRecheck: TimeInterval = 5

    let ownPID: pid_t
    let ownBundleID: String?

    /// A process with something pending: a dwell running, or a call.
    private struct Tracked {
        var bundleID: String?
        var bothSince: TimeInterval?
        var inCall = false
        var inputStoppedSince: TimeInterval?
        var isIdle: Bool { !inCall && bothSince == nil }
    }

    private var tracked: [pid_t: Tracked] = [:]
    private var lastObserved: TimeInterval?

    init(ownPID: pid_t, ownBundleID: String?) {
        self.ownPID = ownPID
        self.ownBundleID = ownBundleID
    }

    /// Takes a snapshot of every audio process at `now` (seconds on a monotonic clock) and returns what started or
    /// ended, in pid order. A process missing from the snapshot runs nothing.
    mutating func observe(_ processes: [AudioProcessState], at now: TimeInterval) -> [CallEvent] {
        lastObserved = now
        var seen: [pid_t: AudioProcessState] = [:]
        for process in processes where !isTranscribe(process) { seen[process.pid] = process }
        var events: [CallEvent] = []
        for pid in Set(tracked.keys).union(seen.keys).sorted() {
            let process = seen[pid]
            var entry = tracked[pid] ?? Tracked()
            if let bundleID = process?.bundleID { entry.bundleID = bundleID }
            let input = process?.runsInput ?? false
            let output = process?.runsOutput ?? false
            if entry.inCall {
                let stopped: TimeInterval? = input ? nil : entry.inputStoppedSince ?? now
                entry.inputStoppedSince = stopped
                if let stopped, now - stopped >= Self.endDwell {
                    events.append(.ended(bundleID: entry.bundleID, pid: pid))
                    entry = Tracked(bundleID: entry.bundleID)
                }
            } else if input && output {
                let since = entry.bothSince ?? now
                entry.bothSince = since
                if now - since >= Self.startDwell {
                    events.append(.started(bundleID: entry.bundleID, pid: pid))
                    entry = Tracked(bundleID: entry.bundleID, inCall: true)
                }
            } else {
                entry.bothSince = nil
            }
            tracked[pid] = entry.isIdle ? nil : entry
        }
        return events
    }

    /// When the watcher must read again even if no notice comes: the earliest dwell that would end then, and during a
    /// call `inCallRecheck` after the last read. Nil when nothing is pending.
    var nextCheck: TimeInterval? {
        tracked.values.compactMap { entry -> TimeInterval? in
            if entry.inCall {
                return entry.inputStoppedSince.map { $0 + Self.endDwell } ?? lastObserved.map { $0 + Self.inCallRecheck }
            }
            return entry.bothSince.map { $0 + Self.startDwell }
        }.min()
    }

    private func isTranscribe(_ process: AudioProcessState) -> Bool {
        process.pid == ownPID || (ownBundleID != nil && process.bundleID == ownBundleID)
    }
}
#endif
