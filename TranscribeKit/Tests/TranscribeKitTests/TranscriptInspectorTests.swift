import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Mac transcript's inspector: its tabs and remembered state, and the Info tab's people, sections and source.
@Suite("TranscriptInspector")
struct TranscriptInspectorTests {
    @Test @MainActor func tabsAndTheDefaultState() {
        #expect(TranscriptInspectorTab.allCases.map(\.title) == ["Summary", "Info", "Chat"])
        #expect(TranscriptInspectorTab.allCases.map(\.rawValue) == ["summary", "info", "chat"])
        #expect(TranscriptInspectorState() == TranscriptInspectorState(isOpen: true, tab: .summary))
        #expect(TranscriptInspectorState(isOpen: false, tabRaw: "info") == TranscriptInspectorState(isOpen: false, tab: .info))
        #expect(TranscriptInspectorState(isOpen: true, tabRaw: "notes").tab == .summary, "a tab this build doesn't know")
        #expect(TranscriptInspectorState(isOpen: true, tab: .chat).tabRaw == "chat")
        // The stored defaults make the default state.
        #expect(TranscriptInspectorState(isOpen: AppSettings.defaultMacInspectorOpen,
                                         tabRaw: AppSettings.defaultMacInspectorTab) == TranscriptInspectorState())
    }

    @Test func chatOpenIsTheInspectorAtChat() {
        var state = TranscriptInspectorState()
        #expect(!state.showsChat)
        state.setShowsChat(true)
        #expect(state == TranscriptInspectorState(isOpen: true, tab: .chat) && state.showsChat)
        state.setShowsChat(false)
        #expect(state == TranscriptInspectorState(isOpen: false, tab: .chat) && !state.showsChat)
        state.setShowsChat(true)
        #expect(state.showsChat, "opens again at Chat")
        // Hiding chat while another tab shows changes nothing.
        var info = TranscriptInspectorState(isOpen: true, tab: .info)
        info.setShowsChat(false)
        #expect(info == TranscriptInspectorState(isOpen: true, tab: .info))
        #expect(!TranscriptInspectorState(isOpen: false, tab: .chat).showsChat)
    }

    static func speaker(_ ordinal: Int, _ label: SpeakerLabelState, name: String, seconds: Double,
                        profile: UUID? = nil, suggested: String? = nil, discarded: Bool = false) -> TranscriptSpeaker {
        TranscriptSpeaker(key: "S\(ordinal)", ordinal: ordinal, slot: ordinal - 1, label: label, name: name,
                          profileID: profile, suggestedProfileID: suggested == nil ? nil : UUID(),
                          suggestedName: suggested, cleanSeconds: seconds, totalSeconds: seconds, isDiscarded: discarded)
    }

    /// Board M-Transcript-Info: Liam (You) 18:20 · 44%, Karan (Recognised) 16:02 · 38%, Speaker 3 5:02 · 12%,
    /// Speaker 4 (Priya?) 2:46 · 6% (the board's figures round to 43, 38, 12 and 7 of these four).
    @Test func theInfoTabsPeople() {
        let me = UUID()
        let speakers = [
            Self.speaker(1, .autoLabelled, name: "Karan", seconds: 962, profile: UUID()),
            Self.speaker(2, .named, name: "Liam", seconds: 1_100, profile: me),
            Self.speaker(3, .unnamed, name: "Speaker 3", seconds: 302),
            Self.speaker(4, .suggested, name: "Speaker 4", seconds: 166, suggested: "Priya"),
            Self.speaker(5, .unnamed, name: "Speaker 5", seconds: 4_000, discarded: true),
        ]
        let people = TranscriptInfo.people(speakers, meProfileID: me)
        #expect(people.map(\.name) == ["Liam", "Karan", "Speaker 3", "Speaker 4"], "most talk first, discarded left out")
        #expect(people.map(\.note) == ["You", "Recognised", nil, "Priya?"])
        #expect(people.map(\.talkText) == ["18:20 · 43%", "16:02 · 38%", "5:02 · 12%", "2:46 · 7%"])
        #expect(people.map(\.seconds) == [1_100, 962, 302, 166])
        #expect(abs(people.reduce(0) { $0 + $1.share } - 1) < 0.000_001)
        #expect(people.map(\.label) == [.named, .autoLabelled, .unnamed, .suggested])
        #expect(people.map(\.slot) == [1, 0, 2, 3])
        #expect(people.map(\.id) == ["S2", "S1", "S3", "S4"])
    }

    @Test func notesAndEdges() {
        let me = UUID()
        // An automatic label of the user's own profile reads "You"; with no me profile, "Recognised".
        let mine = Self.speaker(1, .autoLabelled, name: "Liam", seconds: 10, profile: me)
        #expect(TranscriptInfo.people([mine], meProfileID: me).first?.note == "You")
        #expect(TranscriptInfo.people([mine], meProfileID: nil).first?.note == "Recognised")
        // A suggestion with no name to ask about has no note.
        let bare = Self.speaker(2, .suggested, name: "Speaker 2", seconds: 10)
        #expect(TranscriptInfo.people([bare], meProfileID: me).first?.note == nil)
        // Nobody talked: no division by zero.
        let silent = TranscriptInfo.people([Self.speaker(1, .unnamed, name: "Speaker 1", seconds: 0)], meProfileID: nil)
        #expect(silent.first?.share == 0 && silent.first?.talkText == "0:00 · 0%")
        #expect(TranscriptInfo.people([], meProfileID: nil).isEmpty)
        // Ties keep speaker order.
        let tie = [Self.speaker(2, .unnamed, name: "Speaker 2", seconds: 30),
                   Self.speaker(1, .unnamed, name: "Speaker 1", seconds: 30)]
        #expect(TranscriptInfo.people(tie, meProfileID: nil).map(\.name) == ["Speaker 1", "Speaker 2"])
        #expect(TranscriptInfo.talkText(seconds: 3_725, share: 1) == "1:02:05 · 100%")
        #expect(TranscriptInfo.youNote == "You" && TranscriptInfo.recognisedNote == "Recognised")
    }

    @Test func sectionsAndTheSourceLine() {
        #expect(TranscriptInfo.sections == ["People", "Space", "Tags", "Sections", "Shared with", "Source"])
        #expect(TranscriptInfo.sourceLine(source: .both, platform: .mac)
                == "Microphone and Mac audio · recorded on this Mac")
        #expect(TranscriptInfo.sourceLine(source: .microphone, platform: .iPhone) == "Microphone · recorded on this iPhone")
        #expect(TranscriptInfo.sourceLine(source: .macAudio, platform: .mac) == "Mac audio only · recorded on this Mac")
        #expect(TranscriptInfo.sourceLine(source: nil, platform: .mac) == "Recorded on this Mac")
        // A recording synced from another device never says "this".
        #expect(TranscriptInfo.sourceLine(source: .microphone, platform: .iPhone, onThisDevice: false)
                == "Microphone · recorded on an iPhone")
        #expect(TranscriptInfo.sourceLine(source: .both, platform: .mac, onThisDevice: false)
                == "Microphone and Mac audio · recorded on a Mac")
        #expect(TranscriptInfo.sourceLine(source: nil, platform: .iPad, onThisDevice: false) == "Recorded on an iPad")
    }
}
