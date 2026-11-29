import Foundation
import Testing
@testable import TranscribeKit

/// The iPhone's always-on notifications (`AlwaysOnNotice.plan`): never on the Mac, never while in front, one
/// "Always-on is off" per off episode, and none for a recording or a dictation.
@Suite struct AlwaysOnNoticeTests {
    static let statuses: [AlwaysOnStatus] = {
        var all: [AlwaysOnStatus] = [.off, .starting, .listening]
        all += AlwaysOnStatus.Unavailable.allCases.map { .unavailable($0) }
        all += AlwaysOnStatus.PauseKind.allCases.map { .paused($0) }
        all += AlwaysOnStatus.NeedsReason.allCases.map { .needsYou($0) }
        return all
    }()

    static let events: [AlwaysOnNotice.Event] = [.interrupted, .statusChanged, .backgroundLaunch(offNoticeSent: false),
                                                 .backgroundLaunch(offNoticeSent: true)]

    static func background(_ old: AlwaysOnStatus, _ new: AlwaysOnStatus,
                           _ event: AlwaysOnNotice.Event = .statusChanged) -> AlwaysOnNotice.Effect {
        AlwaysOnNotice.plan(old: old, new: new, platform: .iPhone, inFront: false, event: event)
    }

    @Test func neverOnTheMac() {
        for old in Self.statuses {
            for new in Self.statuses {
                for event in Self.events {
                    for inFront in [true, false] {
                        #expect(AlwaysOnNotice.plan(old: old, new: new, platform: .mac, inFront: inFront, event: event)
                                == .none, "\(old) → \(new) \(event)")
                    }
                }
            }
        }
    }

    /// In front nothing is ever scheduled; any change clears what was there.
    @Test func neverInFront() {
        for platform in [DevicePlatform.iPhone, .iPad] {
            for old in Self.statuses {
                for new in Self.statuses {
                    for event in Self.events {
                        let effect = AlwaysOnNotice.plan(old: old, new: new, platform: platform, inFront: true, event: event)
                        let expected: AlwaysOnNotice.Effect = event == .statusChanged && old == new ? .none : .clear
                        #expect(effect == expected, "\(platform) \(old) → \(new) \(event)")
                    }
                }
            }
        }
    }

    @Test func anInterruptionInTheBackgroundWaitsTenSeconds() {
        #expect(Self.background(.listening, .paused(.call), .interrupted) == .schedule(.call, after: 10))
        #expect(AlwaysOnNotice.callDelay == 10)
        #expect(AlwaysOnNotice.plan(old: .listening, new: .paused(.call), platform: .iPad, inFront: false,
                                    event: .interrupted) == .schedule(.call, after: 10))
    }

    @Test func conditionPausesPostAtOnce() {
        #expect(Self.background(.listening, .paused(.lowPower)) == .schedule(.lowPower, after: 0))
        #expect(Self.background(.listening, .paused(.hot)) == .schedule(.hot, after: 0))
        #expect(Self.background(.listening, .paused(.storage)) == .schedule(.storage, after: 0))
        #expect(Self.background(.paused(.lowPower), .paused(.hot)) == .schedule(.hot, after: 0))
    }

    @Test func waitingForTheUserPostsAtOnce() {
        #expect(Self.background(.paused(.call), .needsYou(.call)) == .schedule(.call, after: 0))
        #expect(Self.background(.listening, .needsYou(.stopped)) == .schedule(.stopped, after: 0))
        #expect(Self.background(.paused(.retrying), .needsYou(.stopped)) == .schedule(.stopped, after: 0))
        // The condition pause before it has already posted its own notice.
        for kind in [AlwaysOnStatus.PauseKind.lowPower, .hot, .storage] {
            #expect(Self.background(.paused(kind), .needsYou(.condition)) == .none, "\(kind)")
        }
        #expect(Self.background(.listening, .needsYou(.condition)) == .schedule(.stopped, after: 0))
        // The relaunch notice belongs to the background launch, once per episode.
        #expect(Self.background(.starting, .needsYou(.relaunched)) == .none)
    }

    @Test func listeningClears() {
        for old in Self.statuses where old != .listening {
            #expect(Self.background(old, .listening) == .clear, "\(old)")
            #expect(Self.background(old, .listening, .backgroundLaunch(offNoticeSent: false)) == .clear, "\(old)")
        }
        #expect(Self.background(.listening, .off) == .clear)
    }

    @Test func aRecordingOrADictationPostsNothing() {
        for old in Self.statuses {
            #expect(Self.background(old, .paused(.recording)) == .none, "\(old)")
            #expect(Self.background(old, .paused(.dictating)) == .none, "\(old)")
        }
    }

    @Test func otherChangesPostNothing() {
        let quiet: [AlwaysOnStatus] = [.starting, .paused(.call), .paused(.retrying), .paused(.asleep),
                                       .paused(.userSwitched), .paused(.micSilent), .unavailable(.micDenied)]
        for new in quiet {
            #expect(Self.background(.listening, new) == .none, "\(new)")
        }
        // No change, no notice.
        for status in Self.statuses {
            #expect(Self.background(status, status) == .none, "\(status)")
        }
    }

    @Test func aBackgroundLaunchPostsOneNoticePerOffEpisode() {
        #expect(Self.background(.starting, .starting, .backgroundLaunch(offNoticeSent: false)) == .schedule(.relaunched, after: 0))
        #expect(Self.background(.starting, .starting, .backgroundLaunch(offNoticeSent: true)) == .none)
        #expect(Self.background(.off, .off, .backgroundLaunch(offNoticeSent: false)) == .none)
        #expect(Self.background(.starting, .unavailable(.debugBuild), .backgroundLaunch(offNoticeSent: false)) == .none)
        #expect(Self.background(.starting, .listening, .backgroundLaunch(offNoticeSent: false)) == .clear)

        // An episode, as the controller runs it: it sets `offNoticeSent` after posting, and clears it once listening.
        var sent = false
        var posted = 0
        func launch() {
            if case .schedule(.relaunched, _) = Self.background(.starting, .starting, .backgroundLaunch(offNoticeSent: sent)) {
                posted += 1
                sent = true
            }
        }
        launch()
        launch()
        launch()
        #expect(posted == 1)
        // Opened, listening: the episode ends.
        #expect(AlwaysOnNotice.plan(old: .starting, new: .listening, platform: .iPhone, inFront: true, event: .statusChanged) == .clear)
        sent = false
        launch()
        launch()
        #expect(posted == 2)
    }
}
