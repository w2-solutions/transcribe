import Foundation
import Testing
@testable import TranscribeKit

/// Follow playback and "Back to now" (redesign §5.4): one test per rule.
@Suite("Follow playback")
struct FollowPlaybackTests {
    /// Playing turn 3, following, visible.
    static func playing(turn: Int = 3) -> FollowPlayback {
        var f = FollowPlayback()
        _ = f.handle(.playbackStarted)
        _ = f.handle(.playingTurnChanged(turn))
        return f
    }

    @Test func startsFollowingWithTheTurnVisible() {
        let f = FollowPlayback()
        #expect(f.isFollowing && !f.isPlaying && f.playingTurn == nil && f.playingTurnVisible && !f.voiceOverRunning)
        #expect(!f.showsBackToNow)
    }

    @Test func playingTurnChangedScrollsWhileFollowingAndPlaying() {
        var f = Self.playing()
        #expect(f.handle(.playingTurnChanged(4)) == 4)
        #expect(f.playingTurn == 4)
        #expect(f.handle(.playingTurnChanged(nil)) == nil)
        #expect(f.playingTurn == nil)
        // Not following: stored, no scroll.
        _ = f.handle(.userScrolled)
        #expect(f.handle(.playingTurnChanged(5)) == nil)
        #expect(f.playingTurn == 5)
        // Paused: no scroll.
        var paused = FollowPlayback()
        #expect(paused.handle(.playingTurnChanged(2)) == nil)
        #expect(paused.playingTurn == 2)
    }

    @Test func playbackStartedFollowsAndScrollsOnlyWhenTheTurnIsOffScreen() {
        var f = FollowPlayback()
        _ = f.handle(.playingTurnChanged(6))
        _ = f.handle(.userScrolled)
        #expect(f.handle(.playbackStarted) == nil, "visible: no scroll")
        #expect(f.isPlaying && f.isFollowing)
        _ = f.handle(.playbackPaused)
        _ = f.handle(.userScrolled)
        _ = f.handle(.playingTurnVisibility(visible: false, isBelow: true))
        #expect(f.handle(.playbackStarted) == 6)
        #expect(f.isFollowing)
    }

    @Test func playbackPausedKeepsFollowing() {
        var f = Self.playing()
        #expect(f.handle(.playbackPaused) == nil)
        #expect(!f.isPlaying && f.isFollowing)
        var notFollowing = Self.playing()
        _ = notFollowing.handle(.userScrolled)
        _ = notFollowing.handle(.playbackPaused)
        #expect(!notFollowing.isFollowing, "following state kept")
    }

    @Test func userScrolledStopsFollowing() {
        var f = Self.playing()
        #expect(f.handle(.userScrolled) == nil)
        #expect(!f.isFollowing)
    }

    @Test func searchSteppedStopsFollowing() {
        var f = Self.playing()
        #expect(f.handle(.searchStepped) == nil)
        #expect(!f.isFollowing)
        #expect(f.handle(.playingTurnChanged(4)) == nil, "a current search hit holds the scroll until Back to now")
    }

    @Test func tappedTurnFollowsFromItWithoutScrolling() {
        var f = Self.playing()
        _ = f.handle(.userScrolled)
        _ = f.handle(.playingTurnVisibility(visible: false, isBelow: false))
        #expect(f.handle(.tappedTurn(9)) == nil)
        #expect(f.isFollowing && f.playingTurn == 9 && f.playingTurnVisible)
    }

    @Test func scrubbedFollowsAndScrollsToTheNewPosition() {
        var f = Self.playing()
        _ = f.handle(.userScrolled)
        #expect(f.handle(.scrubbed(to: 40)) == 40, "the turn it landed in, not the one playing before")
        #expect(f.isFollowing && f.playingTurn == 40)
        #expect(f.handle(.playingTurnChanged(40)) == nil, "the probe catching up scrolls nothing more")
    }

    @Test func scrubbedWhilePausedStillScrolls() {
        var f = Self.playing()
        _ = f.handle(.playbackPaused)
        #expect(f.handle(.scrubbed(to: 40)) == 40)
        #expect(f.handle(.playingTurnChanged(40)) == nil)
        #expect(!f.isPlaying && f.isFollowing)
    }

    @Test func dragTicksInTheSameVisibleTurnScrollOnce() {
        var f = Self.playing()
        #expect(f.handle(.scrubbed(to: 7)) == 7)
        #expect(f.handle(.scrubbed(to: 7)) == nil)
        #expect(f.handle(.scrubbed(to: 8)) == 8)
        // Scrolled away from it by hand: the same turn is brought back.
        _ = f.handle(.userScrolled)
        _ = f.handle(.playingTurnVisibility(visible: false, isBelow: true))
        #expect(f.handle(.scrubbed(to: 8)) == 8)
        #expect(f.handle(.scrubbed(to: nil)) == nil, "between turns: nothing to scroll to")
    }

    @Test func playingTurnChangedToTheSameTurnScrollsNothing() {
        var f = Self.playing()
        #expect(f.handle(.tappedTurn(9)) == nil)
        #expect(f.handle(.playingTurnChanged(9)) == nil, "the tapped turn is on screen already")
        #expect(f.handle(.playingTurnChanged(10)) == 10)
    }

    @Test func backToNowFollowsAndScrollsToThePlayingTurn() {
        var f = Self.playing()
        _ = f.handle(.userScrolled)
        _ = f.handle(.playingTurnVisibility(visible: false, isBelow: true))
        #expect(f.showsBackToNow)
        #expect(f.handle(.backToNow) == 3)
        #expect(f.isFollowing && !f.showsBackToNow)
    }

    @Test func playingTurnVisibilityStoresVisibleAndDirection() {
        var f = Self.playing()
        _ = f.handle(.userScrolled)
        #expect(f.handle(.playingTurnVisibility(visible: false, isBelow: true)) == nil)
        #expect(!f.playingTurnVisible && f.backToNowDirection == .down)
        _ = f.handle(.playingTurnVisibility(visible: false, isBelow: false))
        #expect(f.backToNowDirection == .up)
        _ = f.handle(.playingTurnVisibility(visible: true, isBelow: false))
        #expect(f.playingTurnVisible && !f.showsBackToNow)
    }

    @Test func voiceOverNeverScrollsAndHidesBackToNow() {
        var f = Self.playing()
        _ = f.handle(.userScrolled)
        _ = f.handle(.playingTurnVisibility(visible: false, isBelow: true))
        #expect(f.showsBackToNow)
        _ = f.handle(.voiceOver(true))
        #expect(f.voiceOverRunning && !f.showsBackToNow)
        #expect(f.handle(.backToNow) == nil)
        #expect(f.handle(.scrubbed(to: 9)) == nil)
        #expect(f.handle(.playingTurnChanged(4)) == nil)
        _ = f.handle(.playbackPaused)
        #expect(f.handle(.playbackStarted) == nil)
        _ = f.handle(.voiceOver(false))
        #expect(f.handle(.playingTurnChanged(5)) == 5)
    }

    @Test func showsBackToNowOnlyWhilePlayingAwayFromTheTurn() {
        var f = Self.playing()
        _ = f.handle(.userScrolled)
        #expect(!f.showsBackToNow, "the turn is still visible")
        _ = f.handle(.playingTurnVisibility(visible: false, isBelow: true))
        #expect(f.showsBackToNow)
        _ = f.handle(.playbackPaused)
        #expect(!f.showsBackToNow, "paused")
        _ = f.handle(.playbackStarted)
        #expect(!f.showsBackToNow, "Play follows again")
        _ = f.handle(.userScrolled)
        _ = f.handle(.playingTurnChanged(nil))
        #expect(!f.showsBackToNow, "no playing turn")
    }
}
