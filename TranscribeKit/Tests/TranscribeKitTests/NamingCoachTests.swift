import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Teaching naming once (glass build, decision 1): who the prompt offers, when it shows, the payoff toast and the
/// first automatic label's line.
@Suite("NamingCoach")
struct NamingCoachTests {
    static func speaker(_ ordinal: Int, _ label: SpeakerLabelState = .unnamed, name: String? = nil,
                        seconds: Double = 60, clean: Double = 20, discarded: Bool = false) -> TranscriptSpeaker {
        TranscriptSpeaker(key: "S\(ordinal)", ordinal: ordinal, slot: ordinal - 1, label: label,
                          name: name ?? "Speaker \(ordinal)", cleanSeconds: clean, totalSeconds: seconds,
                          isDiscarded: discarded)
    }

    @Test func candidatesAreThoseNeedingANameMostTalkFirst() {
        let speakers = [
            Self.speaker(1, seconds: 1_100),
            Self.speaker(2, seconds: 962),
            Self.speaker(3, seconds: 302),
            Self.speaker(4, seconds: 2_000),
            Self.speaker(5, .named, name: "Liam", seconds: 5_000),
            Self.speaker(6, .autoLabelled, name: "Karan", seconds: 4_000),
            Self.speaker(7, seconds: 9_000, discarded: true),
            Self.speaker(8, seconds: 8_000, clean: 1),
        ]
        let found = NamingCoach.candidates(speakers)
        #expect(found.map(\.key) == ["S4", "S1", "S2"], "at most three, the one who talked most first")
        #expect(found.map(\.name) == ["Speaker 4", "Speaker 1", "Speaker 2"])
        #expect(found.first == NamingCoach.Candidate(key: "S4", name: "Speaker 4", slot: 3, totalSeconds: 2_000))
        #expect(found.map(\.id) == found.map(\.key))
        #expect(NamingCoach.maxCandidates == 3)
    }

    @Test func aSuggestedSpeakerIsACandidateAndTiesKeepSpeakerOrder() {
        let speakers = [Self.speaker(2, seconds: 30), Self.speaker(1, .suggested, seconds: 30)]
        #expect(NamingCoach.candidates(speakers).map(\.key) == ["S1", "S2"])
        #expect(NamingCoach.candidates([]).isEmpty)
        #expect(NamingCoach.candidates([Self.speaker(1, .named, name: "Liam")]).isEmpty)
    }

    @Test func thePromptShowsOnlyBeforeTheFirstNameOrNotNow() {
        #expect(NamingCoach.showsPrompt(savedPeople: 0, coachDone: false, stageIsReady: true, candidates: 2))
        #expect(!NamingCoach.showsPrompt(savedPeople: 1, coachDone: false, stageIsReady: true, candidates: 2),
                "a saved person exists")
        #expect(!NamingCoach.showsPrompt(savedPeople: 0, coachDone: true, stageIsReady: true, candidates: 2),
                "named once, or Not now")
        #expect(!NamingCoach.showsPrompt(savedPeople: 0, coachDone: false, stageIsReady: false, candidates: 2),
                "still processing")
        #expect(!NamingCoach.showsPrompt(savedPeople: 0, coachDone: false, stageIsReady: true, candidates: 0),
                "nobody to name")
    }

    @Test func thePromptsWords() {
        #expect(NamingCoach.promptTitle == "Who’s speaking?")
        #expect(NamingCoach.promptBody(platform: .mac)
                == "Name a voice once. Transcribe labels that person here and recognises them in new recordings.")
        #expect(NamingCoach.promptBody(platform: .iPhone)
                == "Name a voice once. Transcribe labels that person in every recording from now on.")
        #expect(NamingCoach.promptBody(platform: .iPad) == NamingCoach.promptBody(platform: .iPhone))
        #expect(NamingCoach.nameButton("Speaker 2") == "Name Speaker 2")
        #expect(NamingCoach.notNow == "Not now")
        #expect(NamingCoach.notNowTitle(platform: .iPhone) == "Not now" && NamingCoach.notNowTitle(platform: .mac) == "Not Now")
    }

    @Test func thePayoff() {
        #expect(NamingCoach.payoff(name: "Priya", turns: 14, remembered: true)
                == "Priya · 14 turns labelled. Recognised automatically in new recordings.")
        #expect(NamingCoach.payoff(name: "Priya", turns: 14, remembered: false) == "Priya · 14 turns labelled.")
        #expect(NamingCoach.payoff(name: "Sam", turns: 1, remembered: false) == "Sam · 1 turn labelled.")
        #expect(NamingCoach.payoff(name: "Sam", turns: 0, remembered: false) == "Sam · 0 turns labelled.")
        #expect(NamingCoach.payoff(name: "Sam", turns: -3, remembered: false) == "Sam · 0 turns labelled.")
        let a = NamingPayoff(name: "Priya", turns: 14, remembered: true)
        let b = NamingPayoff(name: "Priya", turns: 14, remembered: true)
        #expect(a.text == NamingCoach.payoff(name: "Priya", turns: 14, remembered: true))
        #expect(a.id != b.id && a != b, "two saves are two toasts")
    }

    @Test func theFirstAutomaticLabelsLine() {
        let karan = Self.speaker(1, .autoLabelled, name: "Karan")
        let priya = Self.speaker(2, .autoLabelled, name: "Priya")
        let sam = Self.speaker(3, .autoLabelled, name: "Sam")
        let liam = Self.speaker(4, .named, name: "Liam")
        let unnamed = Self.speaker(5)
        #expect(NamingCoach.recognisedLine(alreadySeen: false, speakers: [liam, karan, unnamed])
                == "Recognised Karan automatically.")
        #expect(NamingCoach.recognisedLine(alreadySeen: false, speakers: [karan, priya])
                == "Recognised Karan and Priya automatically.")
        #expect(NamingCoach.recognisedLine(alreadySeen: false, speakers: [karan, priya, sam])
                == "Recognised Karan, Priya and Sam automatically.")
        #expect(NamingCoach.recognisedLine(alreadySeen: true, speakers: [karan]) == nil, "shown once")
        #expect(NamingCoach.recognisedLine(alreadySeen: false, speakers: [liam, unnamed]) == nil)
        #expect(NamingCoach.recognisedLine(alreadySeen: false, speakers: []) == nil)
        let gone = Self.speaker(6, .autoLabelled, name: "Ana", discarded: true)
        #expect(NamingCoach.recognisedLine(alreadySeen: false, speakers: [gone]) == nil)
        #expect(NamingCoach.recognisedLine(alreadySeen: false, speakers: [karan, karan]) == "Recognised Karan automatically.")
    }
}
