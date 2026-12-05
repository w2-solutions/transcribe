import Testing
import TranscribeCore

/// The transcript's heading and the line under it read the same title (M02 review): an automatic title shows in the
/// heading, and the date is never shown twice.
@Suite("Transcript heading")
struct TranscriptHeadingTests {
    static let date = "Wed 3 Dec · 9:30 am"
    static let length = "12:48"

    @Test func theHeadingAndTheSubtitleReadTheSameTitle() {
        for typed in [nil, "Weekly sync"] as [String?] {
            for auto in [nil, "Launch plan"] as [String?] {
                let title = TranscriptHeading.title(typedTitle: typed, autoTitle: auto, dateTitle: Self.date)
                let subtitle = TranscriptHeading.subtitle(typedTitle: typed, autoTitle: auto, dateTitle: Self.date,
                                                          length: Self.length)
                // The date shows exactly once: in the heading or in the line under it.
                #expect((title == Self.date) != subtitle.contains(Self.date), "typed \(typed ?? "nil"), auto \(auto ?? "nil")")
                #expect(subtitle.hasSuffix(Self.length))
            }
        }
    }

    @Test func anAutomaticTitleShowsUntilATitleIsTyped() {
        #expect(TranscriptHeading.title(typedTitle: nil, autoTitle: "Launch plan", dateTitle: Self.date) == "Launch plan")
        #expect(TranscriptHeading.subtitle(typedTitle: nil, autoTitle: "Launch plan", dateTitle: Self.date,
                                           length: Self.length) == "Wed 3 Dec · 9:30 am · 12:48")
        #expect(TranscriptHeading.title(typedTitle: "Weekly sync", autoTitle: "Launch plan", dateTitle: Self.date)
                == "Weekly sync")
        #expect(TranscriptHeading.title(typedTitle: nil, autoTitle: nil, dateTitle: Self.date) == Self.date)
        #expect(TranscriptHeading.subtitle(typedTitle: nil, autoTitle: nil, dateTitle: Self.date, length: Self.length)
                == Self.length)
    }

    @Test func thePlaceholderIsTheAutomaticTitleElseTheDate() {
        #expect(TranscriptHeading.placeholder(autoTitle: "Launch plan", dateTitle: Self.date) == "Launch plan")
        #expect(TranscriptHeading.placeholder(autoTitle: nil, dateTitle: Self.date) == Self.date)
    }

    /// The Rename alert and the field's hint say what an empty field leaves: the automatic title when there is one
    /// (final review: the alert said "the date" for a recording with an automatic title).
    @Test func theEmptyFieldNoteNamesWhatAnEmptyFieldLeaves() {
        #expect(TranscriptHeading.emptyFieldNote(autoTitle: "Launch plan") == "Leave it empty to use the automatic title")
        #expect(TranscriptHeading.emptyFieldNote(autoTitle: nil) == "Leave it empty to show the date")
    }
}
