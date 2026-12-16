import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

// A shared copy's sender colour (`home-timeline.md` "A shared copy's card"; tranche 3c): the voice of the person the
// user shares with under the sender's name, else a saved voice with that name, else none (slot 1 on the row).
@Suite("TimelineSenderColours")
struct TimelineSenderColoursTests {
    static let samVoice = UUID()
    static let otherSam = UUID()
    static let priyaVoice = UUID()

    static let voices = [
        TimelineSenderColours.Voice(id: samVoice, name: "Sam", colourSlot: 1),
        TimelineSenderColours.Voice(id: otherSam, name: "sam", colourSlot: 4),
        TimelineSenderColours.Voice(id: priyaVoice, name: "Priya", colourSlot: 2),
    ]

    @Test func aSenderTakesTheColourOfTheVoiceWithTheirName() {
        let slots = TimelineSenderColours.slots(senders: [.init(ownerKey: "k-priya", name: "Priya")], people: [],
                                                voices: Self.voices)
        #expect(slots == ["k-priya": 2])
    }

    @Test func aLinkedPersonWinsOverAVoiceWithTheSameName() {
        let people = [TimelineSenderColours.LinkedPerson(label: "Sam", voiceID: Self.otherSam)]
        let slots = TimelineSenderColours.slots(senders: [.init(ownerKey: "k-sam", name: "Sam")], people: people,
                                                voices: Self.voices)
        #expect(slots == ["k-sam": 4])
    }

    @Test func namesMatchIgnoringCaseSpacesAndDiacritics() {
        let voices = [TimelineSenderColours.Voice(id: UUID(), name: "Zoë", colourSlot: 3)]
        let slots = TimelineSenderColours.slots(senders: [.init(ownerKey: "k", name: "  zoe ")], people: [], voices: voices)
        #expect(slots == ["k": 3])
    }

    @Test func theFirstVoiceWithTheNameWins() {
        let slots = TimelineSenderColours.slots(senders: [.init(ownerKey: "k-sam", name: "SAM")], people: [],
                                                voices: Self.voices)
        #expect(slots == ["k-sam": 1])
    }

    @Test func noNameOrNoVoiceGivesNoColour() {
        let senders = [TimelineSenderColours.Sender(ownerKey: "k-empty", name: " "),
                       TimelineSenderColours.Sender(ownerKey: "k-dana", name: "Dana")]
        #expect(TimelineSenderColours.slots(senders: senders, people: [], voices: Self.voices).isEmpty)
        #expect(TimelineSenderColours.slots(senders: [.init(ownerKey: "k", name: "Sam")], people: [], voices: []).isEmpty)
    }

    @Test func aPersonLinkedToAVoiceThatIsGoneFallsBackToTheName() {
        let people = [TimelineSenderColours.LinkedPerson(label: "Priya", voiceID: UUID())]
        let slots = TimelineSenderColours.slots(senders: [.init(ownerKey: "k", name: "Priya")], people: people,
                                                voices: Self.voices)
        #expect(slots == ["k": 2])
    }

    @Test func slotsAreWrappedToThePalette() {
        let voices = [TimelineSenderColours.Voice(id: UUID(), name: "Ana", colourSlot: SpeakerSlots.paletteCount + 2)]
        let slots = TimelineSenderColours.slots(senders: [.init(ownerKey: "k", name: "Ana")], people: [], voices: voices)
        #expect(slots == ["k": 2])
    }

    @Test func theRowUsesTheSlotAndOtherwiseSlotOne() {
        let item = SharedItem(key: "c1", ownerKey: "k-priya", zoneName: "z", recordingID: UUID(), level: .transcript,
                              title: "Quote", createdAt: Date(timeIntervalSince1970: 1_800_000_000), duration: 60,
                              preview: "", newerFormat: false, isUnseen: false)
        let other = SharedItem(key: "c2", ownerKey: "k-dana", zoneName: "z", recordingID: UUID(), level: .transcript,
                               title: "Notes", createdAt: Date(timeIntervalSince1970: 1_800_000_100), duration: 60,
                               preview: "", newerFormat: false, isUnseen: false)
        let items = TimelineModel.sharedItems([SharedSection(ownerKey: "k-priya", name: "Priya", zoneNames: ["z"], items: [item]),
                                               SharedSection(ownerKey: "k-dana", name: "Dana", zoneNames: ["z"], items: [other])])
        let slots = TimelineSenderColours.slots(senders: [.init(ownerKey: "k-priya", name: "Priya"),
                                                          .init(ownerKey: "k-dana", name: "Dana")],
                                                people: [], voices: Self.voices)
        let tz = TimeZone(identifier: "Australia/Sydney")!
        let locale = Locale(identifier: "en_AU")
        let sections = TimelineModel.sections(items, grouping: .day, scope: .all, spaceNames: [:],
                                              now: Date(timeIntervalSince1970: 1_800_000_200),
                                              calendar: TimelineModel.calendar(timeZone: tz, locale: locale),
                                              locale: locale, senderSlots: slots)
        let senders = sections.flatMap(\.rows).compactMap(\.sender)
        #expect(senders.map(\.slot).sorted() == [1, 2])
        #expect(senders.first { $0.name == "Priya" }?.slot == 2)
        #expect(senders.first { $0.name == "Dana" }?.slot == 1)
    }
}
