import Foundation

/// Whether the transcript scrolls along with playback, and when "Back to now" shows (redesign §4.12, §5.4). Pure: the
/// view sends events and scrolls to the turn `handle` returns.
///
/// Following starts on. Scrolling by hand or stepping through search hits turns it off; a tap on a turn, Play, a seek
/// and Back to now turn it on again. A seek scrolls to where it landed even while paused. While VoiceOver runs the transcript never scrolls by itself and Back to now
/// never shows, so the VoiceOver cursor is never moved under the user.
public struct FollowPlayback: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        case playingTurnChanged(Int?)
        case playbackStarted
        case playbackPaused
        case userScrolled
        case tappedTurn(Int)
        /// A seek from the player (a drag or tap on the scrubber, the skip and VoiceOver adjust actions) to a position
        /// inside `turn` (nil: between turns or past the end).
        case scrubbed(to: Int?)
        case searchStepped
        case backToNow
        /// Whether the playing turn is on screen, and when not, whether it is below the visible part.
        case playingTurnVisibility(visible: Bool, isBelow: Bool)
        case voiceOver(Bool)
    }

    /// Which way "Back to now" points: towards the playing turn.
    public enum Direction: Sendable, Equatable { case up, down }

    public private(set) var isFollowing = true
    public private(set) var isPlaying = false
    public private(set) var playingTurn: Int?
    public private(set) var playingTurnVisible = true
    public private(set) var voiceOverRunning = false
    private var playingTurnIsBelow = true

    public init() {}

    /// Applies the event and returns the turn to scroll to, or nil.
    public mutating func handle(_ event: Event) -> Int? {
        switch event {
        case .playingTurnChanged(let turn):
            // Already known (a tap or a seek told it first): it is on screen or on its way, so no second scroll.
            guard turn != playingTurn else { return nil }
            playingTurn = turn
            guard isFollowing, isPlaying, !voiceOverRunning else { return nil }
            return turn
        case .playbackStarted:
            isPlaying = true
            isFollowing = true
            return playingTurnVisible || voiceOverRunning ? nil : playingTurn
        case .playbackPaused:
            isPlaying = false
            return nil
        case .userScrolled, .searchStepped:
            isFollowing = false
            return nil
        case .tappedTurn(let turn):
            // The tapped turn is on screen: following resumes from it without a scroll.
            isFollowing = true
            playingTurn = turn
            playingTurnVisible = true
            return nil
        case .scrubbed(let turn):
            // The new position, playing or paused: a seek always brings the turn it landed in on screen, once (each
            // drag tick that stays in the same visible turn scrolls nothing).
            let unchanged = turn == playingTurn && isFollowing && playingTurnVisible
            playingTurn = turn
            isFollowing = true
            guard !voiceOverRunning, let turn, !unchanged else { return nil }
            return turn
        case .backToNow:
            isFollowing = true
            return voiceOverRunning ? nil : playingTurn
        case .playingTurnVisibility(let visible, let isBelow):
            playingTurnVisible = visible
            playingTurnIsBelow = isBelow
            return nil
        case .voiceOver(let running):
            voiceOverRunning = running
            return nil
        }
    }

    public var showsBackToNow: Bool {
        isPlaying && !isFollowing && !playingTurnVisible && playingTurn != nil && !voiceOverRunning
    }

    public var backToNowDirection: Direction { playingTurnIsBelow ? .down : .up }
}
