import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Line 2 of a Library row with O1 (the summary's overview in rows, 2026-12-03 at Liam's request; `summaries-ui.md`).
/// The placeholders without an overview are `LibraryQueryTests.previewPlaceholders`.
@Suite("LibraryCardPreview: the summary's overview on line 2")
struct LibraryCardPreviewTests {
    static let start = "Morning. Before we start, can we go through what's left on the list from last week?"
    static let overview = "Liam went through last week's list with Karan."

    /// A ready recording with an overview shows it, trimmed, in place of the transcript's start: not a placeholder,
    /// marked as the overview. A blank overview leaves the transcript's start.
    @Test func overviewReplacesTheTranscriptStart() {
        let shown = LibraryCardPreview.make(previewText: Self.start, overview: "  \(Self.overview)\n",
                                            stage: .ready, noSpeech: false)
        #expect(shown == LibraryCardPreview(text: Self.overview, isPlaceholder: false, isOverview: true))

        let none = LibraryCardPreview.make(previewText: Self.start, overview: nil, stage: .ready, noSpeech: false)
        #expect(none == LibraryCardPreview(text: Self.start, isPlaceholder: false, isOverview: false))
        let blank = LibraryCardPreview.make(previewText: Self.start, overview: " \n ", stage: .ready, noSpeech: false)
        #expect(blank == none)
        // The default leaves the transcript's start, as before O1.
        #expect(LibraryCardPreview.make(previewText: Self.start, stage: .ready, noSpeech: false) == none)
    }

    /// Only a ready recording shows an overview: at every other stage, with or without transcript text and whatever
    /// the queue reason, the result is exactly what it is without one ("Transcribing…", "Processed when setup
    /// finishes.", the capturing and failed lines, or the transcript's start). On a ready recording with no overview
    /// (none, declined, newer or unreadable: `SummaryPreviewCacheTests`), the placeholders stay too.
    @Test func placeholdersUnchangedWithoutReady() {
        for stage in RecordingStage.allCases where stage != .ready {
            for text in ["", Self.start] {
                for reason in [nil, QueueReason.modelsNotReady, .pausedForRecording] {
                    for platform in [DevicePlatform.iPhone, .mac] {
                        let without = LibraryCardPreview.make(previewText: text, stage: stage, noSpeech: false,
                                                              queueReason: reason, platform: platform)
                        let with = LibraryCardPreview.make(previewText: text, overview: Self.overview, stage: stage,
                                                           noSpeech: false, queueReason: reason, platform: platform)
                        #expect(with == without, "stage \(stage), text \(text.isEmpty ? "empty" : "start")")
                        #expect(!with.isOverview)
                    }
                }
            }
        }
        #expect(LibraryCardPreview.make(previewText: "", overview: Self.overview, stage: .transcribing, noSpeech: false)
                == LibraryCardPreview(text: "Transcribing…", isPlaceholder: true))
        // Ready without an overview: the ready placeholders are unchanged.
        #expect(LibraryCardPreview.make(previewText: " ", overview: nil, stage: .ready, noSpeech: true)
                == LibraryCardPreview(text: "No speech found", isPlaceholder: true))
        #expect(LibraryCardPreview.make(previewText: "", overview: "", stage: .ready, noSpeech: false)
                == LibraryCardPreview(text: "No transcript", isPlaceholder: true))
    }
}
