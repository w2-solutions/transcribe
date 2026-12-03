import Foundation
import Observation

/// What stands by for the microphone while nobody owns the gate: always-on listening (`AlwaysOnController`). It holds
/// the microphone only while `CaptureGate.owner` is nil, and hands it over to every owner, strictly.
@MainActor public protocol CaptureStandby: AnyObject {
    /// A claim by `who` succeeded: stop listening now (the teardown may overlap the new owner's permission check).
    func ownerClaimed(_ who: CaptureGate.Owner)
    /// Returns once the standby holds no microphone and has nothing left to stop. No timeout.
    func microphoneReleased() async
    /// The gate is free again: listening may start.
    func ownerReleased()
}

/// One owner of the microphone, and of the model work that follows a capture, at a time: a meeting recording or a
/// dictation (Mac). The recorder claims it in `start()` and gives it back when the recording ends; a dictation claims
/// it when the shortcut is pressed and gives it back once it is idle again, after transcribing and pasting. So a
/// meeting's live text can never run beside a dictation's transcription, and the two never share the microphone.
///
/// Always-on listening is the gate's `standby`, never an owner: a successful claim tells it to stop, an owner awaits
/// `awaitMicrophone()` before it opens the microphone, and the release that frees the gate tells it to listen again.
@MainActor @Observable
public final class CaptureGate {
    public enum Owner: Sendable, Equatable { case meeting, dictation }

    public private(set) var owner: Owner?

    /// Always-on listening, when this app has it. Held weakly: the environment owns it.
    @ObservationIgnored public weak var standby: (any CaptureStandby)?
    /// Called after a successful claim, after the standby was told: the summary jobs cancel the job in flight
    /// (`summaries-engine.md` "Gates").
    @ObservationIgnored public var onClaim: (@MainActor (Owner) -> Void)?
    /// Called after a release that freed the gate, after the standby was told: the summary jobs go on.
    @ObservationIgnored public var onRelease: (@MainActor (Owner) -> Void)?

    /// What a meeting recording started during a dictation says.
    public static let dictationBusyMessage = "Finish dictating first."

    public init() {}

    /// True when the gate was free and now belongs to `who`. A second claim, even by the same owner, is refused.
    /// A successful claim tells the standby to stop listening.
    public func claim(_ who: Owner) -> Bool {
        guard owner == nil else { return false }
        owner = who
        standby?.ownerClaimed(who)
        onClaim?(who)
        return true
    }

    /// Frees the gate if `who` holds it; anything else is ignored, so a late release never frees another owner's claim.
    /// Only a release that frees the gate tells the standby.
    public func release(_ who: Owner) {
        guard owner == who else { return }
        owner = nil
        standby?.ownerReleased()
        onRelease?(who)
    }

    /// Waits until the standby has let go of the microphone (its stop has finished). Returns at once without one.
    /// No timeout: an owner calls it after a successful claim, just before it starts its own capture.
    public func awaitMicrophone() async {
        await standby?.microphoneReleased()
    }
}
