import Foundation
import TranscribeCore
import TranscribeKit

/// A clip of an unnamed voice, played from People's "Needs a name" rows (glass build of 2026-12-19; boards P-People
/// and M-People; `iphone-glass.md` "People"): the clip the Name sheet's Listen plays first (`CleanSpeech.listenClips`),
/// else the start of the speaker's first turn, as the transcript's ask plays it. Nothing is stored or learned.
@MainActor
enum UnnamedVoiceClip {
    /// The player's clip id for this voice.
    static func id(_ voice: PeopleListModel.UnnamedVoice) -> String { "people.unnamed." + voice.id }

    /// The recording's audio is on this device.
    static func canPlay(_ recording: Recording?, env: AppEnvironment) -> Bool {
        guard let recording else { return false }
        return FileManager.default.fileExists(atPath: env.paths.audioURL(fileName: recording.audioFileName).path)
    }

    static func isPlaying(_ voice: PeopleListModel.UnnamedVoice, env: AppEnvironment) -> Bool {
        env.player.playingClipID == id(voice)
    }

    /// Plays the voice's clip, or pauses it while it plays.
    static func toggle(_ voice: PeopleListModel.UnnamedVoice, recording: Recording?, env: AppEnvironment) {
        let clipID = id(voice)
        if env.player.playingClipID == clipID {
            env.player.pause()
            return
        }
        guard let recording else { return }
        let turns = recording.transcript?.turns ?? []
        var clip = CleanSpeech.listenClips(for: voice.key, turns: turns, max: 1).first?.range
        if clip == nil, let turn = turns.first(where: { $0.effectiveSpeakerKey == voice.key }) {
            clip = TimeRange(start: turn.range.start,
                             end: Swift.min(turn.range.end, turn.range.start + AlignmentConfig.default.listenClipMax))
        }
        guard let clip else { return }
        env.player.playClip(url: env.paths.audioURL(fileName: recording.audioFileName), range: clip, id: clipID)
    }

    /// How many turns the voice has in its recording: what naming it labels (as the Name sheet counts them).
    static func turnCount(_ voice: PeopleListModel.UnnamedVoice, recording: Recording?) -> Int {
        (recording?.transcript?.turns ?? []).filter { $0.effectiveSpeakerKey == voice.key }.count
    }
}
