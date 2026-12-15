#if os(macOS)
import CoreAudio
import Foundation
import os

/// One Core Audio client process as the call rule sees it: whether it runs input IO (records) and output IO (plays)
/// now. The bundle id is nil when Core Audio reports none (daemons such as historicalaudiod) or it was not read.
struct AudioProcessState: Equatable, Sendable {
    var pid: pid_t
    var bundleID: String?
    var runsInput: Bool
    var runsOutput: Bool
}

/// A call starting or ending in one process (the bundle id it had when last read).
public enum CallEvent: Equatable, Sendable {
    case started(bundleID: String?, pid: pid_t)
    case ended(bundleID: String?, pid: pid_t)
}

/// When another app on this Mac is in a call (detection only, 2026-12-01; pure, `CallDetectionTests`). A call is one
/// process that records and plays at once: it starts once that process has run input and output IO together for
/// `startDwell`, and ends once its input has been stopped (or the process gone) for `endDwell`. Transcribe never counts,
/// by pid or by any of its bundle ids (its always-on listening and dictation hold the microphone, and a second copy may
/// run, under this copy's bundle id or the installed app's). Each process is judged on its own.
///
/// Limits, not solved: a voice memo or video editor that records while it plays, a screen recorder with the
/// microphone on, another dictation tool with sound, and system daemons that hold the microphone (corespeechd for
/// "Hey Siri", historicalaudiod) all count once they play too; a call app whose recording and playing run in two
/// processes is missed; a browser call carries its helper's bundle id (`com.google.Chrome.helper`), and a process with
/// no bundle of its own can carry another app's id (a command-line test tool did, 2026-12-01).
struct CallRule {
    /// Input and output running together this long in one process starts a call.
    static let startDwell: TimeInterval = 3
    /// A call's input stopped this long ends it.
    static let endDwell: TimeInterval = 5
    /// During a call the watcher reads again this often, since the running flags themselves send no notice.
    static let inCallRecheck: TimeInterval = 5

    let ownPID: pid_t
    /// Transcribe's bundle ids: this copy's, and the installed app's when this copy runs under another.
    let ownBundleIDs: Set<String>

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

    init(ownPID: pid_t, ownBundleIDs: Set<String>) {
        self.ownPID = ownPID
        self.ownBundleIDs = ownBundleIDs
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
        guard process.pid != ownPID else { return true }
        guard let id = process.bundleID else { return false }
        // A test copy's id is one of ours with more after it (`…mac.preview`).
        return ownBundleIDs.contains { id == $0 || id.hasPrefix($0 + ".") }
    }
}

/// Watches Core Audio's client processes for calls (`CallRule`), logs each start and end with the app's bundle id
/// (category `callDetection`, notice, public) and hands each to `onEvent` (the Mac's call prompt, which asks whether to
/// record). It changes no recording itself.
///
/// It reads `kAudioHardwarePropertyProcessObjectList` and, per process, its pid, `kAudioProcessPropertyIsRunningInput`
/// and `kAudioProcessPropertyIsRunningOutput` (and the bundle id of those running either). It reads on notices, not on a
/// timer: the process list (a process added or gone), and per process `kAudioProcessPropertyIsRunning` (its first IO)
/// and `kAudioProcessPropertyDevices` in both scopes (its devices changing, which is the only notice when input starts
/// or stops while it keeps playing). The two running flags send no notice of their own (probe, 2026-12-01), and the
/// device notice came 2.2 s after the input stopped, so it also reads when `CallRule.nextCheck` says: when a dwell is
/// up, and every 5 s during a call. A read took 13 to 44 ms with 43 processes in the probe, most of it waiting for
/// coreaudiod. Notices come in bursts, so one read follows `noticeSettle` after the first. No permission is needed:
/// the probe read all of it in an app with only the App Sandbox entitlement, and no prompt.
public actor CallWatch {
    /// How long notices are left to settle before the one read they cause (a process starting IO sent three in 70 ms).
    static let noticeSettle: Duration = .milliseconds(100)
    /// The notices watched on every process object.
    static let processNotices: [(AudioObjectPropertySelector, AudioObjectPropertyScope)] = [
        (kAudioProcessPropertyIsRunning, kAudioObjectPropertyScopeGlobal),
        (kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput),
        (kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput),
    ]

    private static let log = Logger(subsystem: "ai.w2solutions.transcribe", category: "callDetection")
    private let listenerQueue = DispatchQueue(label: "ai.w2solutions.transcribe.call-detection")
    private let origin = ContinuousClock.now
    private var rule: CallRule
    private let onEvent: @Sendable (CallEvent) -> Void
    private var listeners: [Listener] = []
    /// The process objects watched, with the pid each had when its listeners were added (object ids are reused).
    private var watched: [AudioObjectID: pid_t] = [:]
    private var readQueued = false
    private var recheck: Task<Void, Never>?
    private var started = false

    private struct Listener {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    /// - Parameters:
    ///   - ownBundleIDs: Transcribe's bundle ids (this copy's and the installed app's), so another copy of it never
    ///     counts either.
    ///   - onEvent: Every start and end, in the order the rule gives them, from the watcher's actor.
    public init(ownBundleIDs: Set<String>, onEvent: @escaping @Sendable (CallEvent) -> Void) {
        rule = CallRule(ownPID: getpid(), ownBundleIDs: ownBundleIDs)
        self.onEvent = onEvent
    }

    /// Starts watching for the life of the app. Calling it again does nothing.
    public func start() {
        guard !started else { return }
        started = true
        let status = addListener(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
        if status != noErr {
            Self.log.error("Call detection: cannot watch the process list (\(status, privacy: .public)); reading only at start")
        }
        read()
        Self.log.info("Call detection: watching \(self.watched.count, privacy: .public) audio processes")
    }

    /// One snapshot of every audio process, through the rule; then the next read without a notice.
    private func read() {
        readQueued = false
        let objects = SystemAudioCapture.objectList(AudioObjectID(kAudioObjectSystemObject),
                                                    kAudioHardwarePropertyProcessObjectList)
        var processes: [AudioProcessState] = []
        var pids: [AudioObjectID: pid_t] = [:]
        for object in objects {
            guard let pid = SystemAudioCapture.processPID(object) else { continue }
            pids[object] = pid
            let input = SystemAudioCapture.uint32(object, kAudioProcessPropertyIsRunningInput) == 1
            let output = SystemAudioCapture.uint32(object, kAudioProcessPropertyIsRunningOutput) == 1
            // Only where it can matter: each read is a round trip to coreaudiod.
            let bundleID = input || output ? SystemAudioCapture.string(object, kAudioProcessPropertyBundleID) : nil
            processes.append(AudioProcessState(pid: pid, bundleID: bundleID, runsInput: input, runsOutput: output))
        }
        watch(pids)
        for event in rule.observe(processes, at: now()) {
            switch event {
            case .started(let bundleID, let pid):
                Self.log.notice("Call started: \(bundleID ?? "unknown", privacy: .public) (pid \(pid, privacy: .public))")
            case .ended(let bundleID, let pid):
                Self.log.notice("Call ended: \(bundleID ?? "unknown", privacy: .public) (pid \(pid, privacy: .public))")
            }
            onEvent(event)
        }
        recheck?.cancel()
        recheck = nil
        guard let next = rule.nextCheck else { return }
        let delay = Swift.max(0, next - now())
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.read()
        }
    }

    /// Listens on processes that are new (or whose object id now belongs to another pid), and stops on those gone.
    private func watch(_ pids: [AudioObjectID: pid_t]) {
        for (object, pid) in watched where pids[object] != pid { removeListeners(of: object) }
        for (object, pid) in pids where watched[object] != pid {
            for (selector, scope) in Self.processNotices { addListener(object, selector, scope: scope) }
            watched[object] = pid
        }
    }

    private func noticed() {
        guard !readQueued else { return }
        readQueued = true
        Task { [weak self] in
            try? await Task.sleep(for: Self.noticeSettle)
            await self?.read()
        }
    }

    @discardableResult
    private func addListener(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                             scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> OSStatus {
        var address = SystemAudioCapture.address(selector, scope: scope)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            Task { await self.noticed() }
        }
        let status = AudioObjectAddPropertyListenerBlock(object, &address, listenerQueue, block)
        if status == noErr { listeners.append(Listener(object: object, address: address, block: block)) }
        return status
    }

    private func removeListeners(of object: AudioObjectID) {
        var kept: [Listener] = []
        for var listener in listeners {
            guard listener.object == object else { kept.append(listener); continue }
            _ = AudioObjectRemovePropertyListenerBlock(listener.object, &listener.address, listenerQueue, listener.block)
        }
        listeners = kept
        watched[object] = nil
    }

    /// Seconds on the continuous clock since this watcher was made.
    private func now() -> TimeInterval {
        let elapsed = (ContinuousClock.now - origin).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }
}
#endif
