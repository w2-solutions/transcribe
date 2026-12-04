import Foundation
import Testing
@testable import TranscribeKit

/// Times in chat answers that play (O2, `ChatCitations`, `summaries-ui.md` "Decisions: chat UI").
@Suite struct ChatCitationsTests {
    /// The fake model's fixed chat answer (`FakeChatSession`).
    static let answer = "Karan said the supplier quote comes on Friday [0:04]. Liam agreed to send the drawings [0:12]."

    /// The links of an attributed answer: (the text a link shows, where it plays from).
    private func links(_ s: AttributedString) -> [(String, TimeInterval?)] {
        s.runs.compactMap { run in
            guard let url = run.link else { return nil }
            return (String(s[run.range].characters), ChatCitations.seconds(from: url))
        }
    }

    /// `[m:ss]` and `[h:mm:ss]` are times; minutes and seconds take two digits, and the first part one to three.
    @Test func forms() {
        let found = ChatCitations.parse("At [0:04], then [12:30] and [1:02:03], [00:09], [125:00].", duration: 9_000)
        #expect(found.map(\.text) == ["0:04", "12:30", "1:02:03", "00:09", "125:00"])
        #expect(found.map(\.seconds) == [4, 750, 3_723, 9, 7_500])
        // Not times: a missing second part, three parts too many, letters, spaces, an empty bracket, a fourth part,
        // a value of 60 or more, a first part of four digits.
        for text in ["[0]", "[0:04:05:06]", "[a:bc]", "[0: 04]", "[]", "[0:60]", "[1:60:00]", "[1000:00]", "[:04]",
                     "[0:04", "0:04]", "(0:04)"] {
            #expect(ChatCitations.parse(text, duration: 9_000).isEmpty, "\(text)")
        }
    }

    /// A time past the recording's end stays text; the end itself is within it. A recording with no length has none.
    @Test func outOfRange() {
        #expect(ChatCitations.parse(Self.answer, duration: 20).map(\.seconds) == [4, 12])
        #expect(ChatCitations.parse(Self.answer, duration: 10).map(\.seconds) == [4])
        #expect(ChatCitations.parse(Self.answer, duration: 12).map(\.seconds) == [4, 12])
        #expect(ChatCitations.parse(Self.answer, duration: 0).isEmpty)
        let shown = ChatCitations.attributed(Self.answer, duration: 10, linked: true)
        #expect(String(shown.characters).hasSuffix("the drawings [0:12]."), "Past the end: kept as written")
        #expect(links(shown).map(\.0) == ["0:04"])
    }

    /// A clock time is not a citation.
    @Test func clockTimeStaysText() {
        let text = "The meeting is at [12:34pm], not [12:34]."
        #expect(ChatCitations.parse(text, duration: 3_600).map(\.text) == ["12:34"])
        let shown = ChatCitations.attributed(text, duration: 3_600, linked: true)
        #expect(String(shown.characters) == "The meeting is at [12:34pm], not 12:34.")
    }

    /// Seconds need two digits: "[1:2]" stays text.
    @Test func singleDigitSecondsStayText() {
        #expect(ChatCitations.parse("See [1:2] and [1:02].", duration: 100).map(\.text) == ["1:02"])
        let shown = ChatCitations.attributed("See [1:2] and [1:02].", duration: 100, linked: true)
        #expect(String(shown.characters) == "See [1:2] and 1:02.")
        #expect(links(shown).count == 1)
    }

    /// A linked time shows without its brackets; everything around it is unchanged and not a link.
    @Test func strippedBrackets() {
        let shown = ChatCitations.attributed(Self.answer, duration: 20, linked: true)
        #expect(String(shown.characters)
                == "Karan said the supplier quote comes on Friday 0:04. Liam agreed to send the drawings 0:12.")
        #expect(links(shown).map(\.0) == ["0:04", "0:12"])
        let unlinked = shown.runs.filter { $0.link == nil }.map { String(shown[$0.range].characters) }
        #expect(unlinked == ["Karan said the supplier quote comes on Friday ", ". Liam agreed to send the drawings ", "."])
        // Two times side by side, and a time that is the whole answer.
        #expect(String(ChatCitations.attributed("[0:01][0:02]", duration: 5, linked: true).characters) == "0:010:02")
        #expect(links(ChatCitations.attributed("[0:03]", duration: 5, linked: true)).map(\.0) == ["0:03"])
        // A stray opening bracket before a time: the time is still found.
        #expect(links(ChatCitations.attributed("[[0:03]", duration: 5, linked: true)).map(\.0) == ["0:03"])
    }

    /// Each link plays from its time in whole seconds (`transcribe-time://<seconds>`); any other link is not a time.
    @Test func seconds() {
        let shown = ChatCitations.attributed("From [1:02:03] to [0:04].", duration: 4_000, linked: true)
        #expect(links(shown).map(\.1) == [3_723, 4])
        #expect(ChatCitations.url(seconds: 12).absoluteString == "transcribe-time://12")
        #expect(ChatCitations.seconds(from: ChatCitations.url(seconds: 0)) == 0)
        #expect(ChatCitations.seconds(from: URL(string: "https://12")!) == nil)
        #expect(ChatCitations.seconds(from: URL(string: "transcribe-time://soon")!) == nil)
    }

    /// Without the audio on this device (or while recording) nothing is a link and the answer reads as written.
    @Test func notLinkedWhenAudioCannotPlay() {
        let shown = ChatCitations.attributed(Self.answer, duration: 20, linked: false)
        #expect(String(shown.characters) == Self.answer)
        #expect(links(shown).isEmpty)
    }

    /// Times are links only with the audio here and no recording running; choosing one while a recording runs does
    /// nothing, and without the audio it says where the audio is instead of playing.
    @Test func linkedOnlyWhenChoosingWouldPlay() {
        #expect(ChatCitations.isLinked(canPlay: true, recorderActive: false))
        #expect(!ChatCitations.isLinked(canPlay: false, recorderActive: false))
        #expect(!ChatCitations.isLinked(canPlay: true, recorderActive: true), "Not while recording")
        #expect(!ChatCitations.isLinked(canPlay: false, recorderActive: true))
        #expect(ChatCitations.choice(canPlay: true, recorderActive: false) == .play)
        #expect(ChatCitations.choice(canPlay: false, recorderActive: false) == .cannotPlay)
        #expect(ChatCitations.choice(canPlay: true, recorderActive: true) == .ignore)
        #expect(ChatCitations.choice(canPlay: false, recorderActive: true) == .ignore)
    }

    /// A time plays from itself, but a time at the very end (which `parse` links) starts a second before it.
    @Test func playStart() {
        #expect(ChatCitations.playStart(12, duration: 20) == 12)
        #expect(ChatCitations.playStart(0, duration: 20) == 0)
        #expect(ChatCitations.playStart(-3, duration: 20) == 0)
        #expect(ChatCitations.playStart(19, duration: 20) == 19)
        #expect(ChatCitations.playStart(20, duration: 20) == 19, "The end itself")
        #expect(abs(ChatCitations.playStart(95, duration: 95.03) - 94.03) < 1e-9)
        #expect(ChatCitations.playStart(1, duration: 0.5) == 0, "A recording under a second")
    }

    /// The bug this guards: a link at the recording's length seeked to the end, and the player took that as finished
    /// and played from 0:00. From `playStart` it plays from the last second.
    @MainActor @Test func aTimeAtTheEndPlaysTheEndNotTheStart() throws {
        var made: ScriptedBackend?
        let player = PlaybackController(backend: { _ in let b = ScriptedBackend(duration: 20); made = b; return b })
        try player.load(url: URL(fileURLWithPath: "/tmp/citation.wav"))
        let seconds = try #require(ChatCitations.parse("At the end [0:20].", duration: 20).first?.seconds)
        player.seek(to: ChatCitations.playStart(TimeInterval(seconds), duration: player.duration))
        player.play()
        #expect(player.isPlaying)
        #expect(player.currentTime == 19, "Not rewound to 0:00")
        #expect(made?.currentTime == 19)
    }

    /// The iPhone chat header's play/pause: only for this recording's audio, part-way or playing, with no clip
    /// playing and no recording running.
    @Test func playPauseShows() {
        let url = URL(fileURLWithPath: "/tmp/a.wav")
        let other = URL(fileURLWithPath: "/tmp/b.wav")
        func shows(recorderActive: Bool = false, loaded: URL? = url, clip: String? = nil, isPlaying: Bool = true,
                   at time: TimeInterval = 3) -> Bool {
            ChatCitations.showsPlayPause(recorderActive: recorderActive, loadedURL: loaded, url: url,
                                         playingClipID: clip, isPlaying: isPlaying, currentTime: time)
        }
        #expect(shows())
        #expect(shows(isPlaying: false), "Paused part-way")
        #expect(shows(at: 0), "Playing from the start")
        #expect(!shows(isPlaying: false, at: 0), "Before playback starts")
        #expect(!shows(recorderActive: true), "Not while recording")
        #expect(!shows(clip: "sample"), "Not while a voice sample clip plays")
        #expect(!shows(loaded: other), "Another recording's audio")
        #expect(!shows(loaded: nil), "Nothing loaded")
    }

    /// An answer still streaming may end in half a time: nothing links until it closes.
    @Test func halfATimeWhileStreaming() {
        #expect(ChatCitations.parse("comes on Friday [0:0", duration: 20).isEmpty)
        #expect(String(ChatCitations.attributed("comes on Friday [0:0", duration: 20, linked: true).characters)
                == "comes on Friday [0:0")
    }
}
