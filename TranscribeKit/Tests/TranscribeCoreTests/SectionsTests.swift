import Foundation
import Testing
@testable import TranscribeCore

@Suite("Sections and tag descriptions (V13)")
struct SectionsTests {
    let a = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!
    let b = UUID(uuidString: "00000000-0000-4000-8000-00000000000B")!

    @Test func sectionsAreSortedAndUniqueByStart() {
        let s = RecordingSections(sections: [
            RecordingSection(start: 300, title: " Budget ", byHand: true),
            RecordingSection(start: 0, title: "Intro", byHand: false),
            RecordingSection(start: 300, title: "Dup", byHand: true),
        ]).normalised()
        #expect(s.sections.map(\.start) == [0, 300])
        #expect(s.sections[1].title == "Budget" || s.sections[1].title == "Dup")
        #expect(s.section(at: 10)?.title == "Intro")
        #expect(s.section(at: 400)?.start == 300)
    }

    @Test func encodedIsStableAndRoundTrips() {
        let s = RecordingSections(sections: [RecordingSection(start: 12.5, title: "Plan", tagIDs: [b, a, a], byHand: true)],
                                  foundBy: "Haiku 5.5", aiDone: true)
        let data = s.encoded()
        #expect(RecordingSections.decode(data) == s.normalised())
        #expect(RecordingSections.decode(data).encoded() == data)
        #expect(RecordingSections.decode(data).sections[0].tagIDs == [a, b])
        #expect(RecordingSections.decode(data).firstSection(tagged: b)?.title == "Plan")
    }

    @Test func unreadableBytesReadAsNoSections() {
        #expect(RecordingSections.decode(nil) == RecordingSections())
        #expect(RecordingSections.decode(Data("nope".utf8)) == RecordingSections())
        // Removing the last section is still a value.
        #expect(!RecordingSections().encoded().isEmpty)
    }

    @Test func descriptionRoundTripsAndKeepsAClear() {
        let when = Date(timeIntervalSince1970: 1_766_000_000.123)
        let d = TagDescription(text: "  Client calls.  ", byHand: false, updatedAt: when, basedOn: 5)
        #expect(d.text == "Client calls.")
        let back = TagDescription.decode(d.encoded())
        #expect(back?.text == "Client calls." && back?.basedOn == 5 && back?.byHand == false)
        #expect(back?.encoded() == d.encoded())
        let cleared = TagDescription(text: "", byHand: true, updatedAt: when)
        #expect(TagDescription.decode(cleared.encoded())?.isEmpty == true)
        #expect(TagDescription.decode(nil) == nil)
        #expect(TagDescription(text: String(repeating: "x", count: 400), byHand: true, updatedAt: when).text.count
                == TagDescription.maxLength)
    }
}
