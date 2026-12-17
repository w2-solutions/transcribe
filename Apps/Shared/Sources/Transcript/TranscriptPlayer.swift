import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's one bottom slot (redesign §2.3.5), never two things at once: the player bar (the boards' capsule
/// floating on the iPhone, a bar docked across the column on the Mac; `PlayerBar`) while the
/// audio is here and nothing records, "Playback is off while recording" while a recording runs, or the audio banner
/// (where the audio is, with Download Now or Try Again) while the audio is not on this device. When the file lands the
/// slot crossfades to the player. A tap on a turn that cannot play pulses the slot once (`pulse`).
///
/// The slot is a recording's (`RecordingAudioState`, audio sync's banner) or a shared copy's (`SharedAudioState`, its
/// own banner whose Download Now asks the recipient's coordinator; `sharing-ui.md` "Player").
struct TranscriptPlayer: View {
    /// Whose audio the slot is about.
    enum Slot {
        case recording(RecordingAudioState, UUID)
        /// A shared copy's audio, by copy key.
        case shared(SharedAudioState, String)

        /// The audio is here and can play.
        var canPlay: Bool {
            switch self {
            case .recording(let audio, _): audio.canPlay
            case .shared(let audio, _): audio.playableURL != nil
            }
        }
    }

    let audioURL: URL
    let peaks: [Float]
    let duration: TimeInterval
    let turns: [Turn]
    let marks: [TimeInterval]
    let slotForKey: (SpeakerKey) -> Int?
    /// False while a recording runs (playback would fight capture for the audio session).
    var showsPlayer: Bool = true
    /// The audio's state: anything but `canPlay` shows the audio banner in the slot.
    let slot: Slot
    /// Bumped when a tapped turn could not play: the slot pulses once (scale 1.03 over 0.2 s; none under Reduce Motion).
    var pulse: Int = 0
    /// The user moved the playhead (drag, tap, skip or VoiceOver adjust) to this time; follow playback scrolls there.
    var onScrub: (TimeInterval) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if !slot.canPlay {
                banner
                    .padding(.horizontal, 12)
                    .padding(.bottom, 2)
                    .transition(.opacity)
            } else if showsPlayer {
                // The bar count follows the scrubber's measured width (PlayerBar), so Dynamic Type never
                // pushes the waveform under the buttons.
                let covering = Self.coveringTurns(turns, duration: duration)
                LivePlayerBar(audioURL: audioURL, fallbackDuration: duration, marks: marks, onScrub: onScrub,
                              bars: { [peaks, duration, slotForKey] count in
                                  WaveformBars.bars(peaks: peaks, count: count, duration: duration, turns: covering,
                                                    slotForKey: slotForKey, fallback: DS.Colour.ink)
                              })
                    #if os(iOS)
                    // The boards' floating capsule (T-iPhone-Transcript).
                    .frame(height: DS.Size.playerHeight)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 2)
                    #endif
                    // The Mac's bar is docked across the transcript column, hairline above (T-Mac-Transcript).
                    .transition(.opacity)
            } else {
                Text("Playback is off while recording")
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 36)
                    .glassEffect(.regular, in: .capsule)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 2)
                    .accessibilityIdentifier("player.offWhileRecording")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: slot.canPlay)
        .keyframeAnimator(initialValue: 1.0, trigger: pulse) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            if reduceMotion || pulse == 0 {
                LinearKeyframe(1.0, duration: 0.01)
            } else {
                CubicKeyframe(1.03, duration: 0.1)
                CubicKeyframe(1.0, duration: 0.1)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var banner: some View {
        switch slot {
        case .recording(let audio, let id): AudioBanner(state: audio, recordingID: id)
        case .shared(let audio, let key): SharedAudioBanner(state: audio, copyKey: key)
        }
    }

    /// Turns stretched to meet each other (first from 0, last to the end), so pauses between turns take the
    /// colour of the speaker before them instead of breaking the waveform.
    static func coveringTurns(_ turns: [Turn], duration: TimeInterval) -> [Turn] {
        let spoken = turns.filter { $0.effectiveSpeakerKey != nil }.sorted { $0.range.start < $1.range.start }
        return spoken.enumerated().map { i, turn in
            var t = turn
            let start = i == 0 ? 0 : turn.range.start
            let end = i + 1 < spoken.count ? spoken[i + 1].range.start : Swift.max(duration, turn.range.end)
            t.range = TimeRange(start: start, end: Swift.max(start, end))
            return t
        }
    }
}

/// The only part that observes the 20 Hz playback position.
private struct LivePlayerBar: View {
    let audioURL: URL
    let fallbackDuration: TimeInterval
    let marks: [TimeInterval]
    let onScrub: (TimeInterval) -> Void
    let bars: (Int) -> [WaveformBars.Bar]
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let player = env.player
        let isThisFile = player.loadedURL == audioURL
        PlayerBar(isPlaying: isThisFile && player.isPlaying && player.playingClipID == nil,
                  currentTime: isThisFile ? player.currentTime : 0,
                  duration: isThisFile && player.duration > 0 ? player.duration : fallbackDuration,
                  rate: player.rate,
                  barsForCount: bars,
                  markers: marks,
                  onTogglePlay: {
                      ensureLoaded()
                      if player.playingClipID != nil { player.play() } else { player.toggle() }
                  },
                  onSeek: { t in ensureLoaded(); player.seek(to: t); onScrub(t) },
                  onCycleRate: { player.cycleRate() })
    }

    private func ensureLoaded() { try? env.player.load(url: audioURL) }
}
