import Foundation
import SwiftData
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// `RecordingSource.alwaysOn`: a span saved from always-on listening's buffer. It is stored as its raw value with no
/// schema change, and a value a build does not know still reads as the microphone, as builds before it read
/// "alwaysOn".
@Suite("Recording source: always-on")
@MainActor
struct RecordingSourceAlwaysOnTests {
    @Test func theRawValueIsStable() {
        #expect(RecordingSource.alwaysOn.rawValue == "alwaysOn")
        #expect(RecordingSource(rawValue: "alwaysOn") == .alwaysOn)
        #expect(RecordingSource.microphone.rawValue == "microphone")
        #expect(RecordingSource.imported.rawValue == "imported")
    }

    @Test func roundTripsThroughCodable() throws {
        let data = try JSONEncoder().encode([RecordingSource.alwaysOn])
        #expect(String(decoding: data, as: UTF8.self) == #"["alwaysOn"]"#)
        #expect(try JSONDecoder().decode([RecordingSource].self, from: data) == [.alwaysOn])
    }

    @Test func aStoredAlwaysOnRecordingReadsBack() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let id = UUID()
        try h.store.createRecording(id: id, createdAt: Seeds.Dates.d, audioFileName: h.paths.newAudioFileName(for: id),
                                    source: .alwaysOn)
        let r = try h.recording(id)
        #expect(r.sourceRaw == "alwaysOn")
        #expect(r.source == .alwaysOn)
    }

    /// What a build that predates a source sees: the schema accessor falls back to the microphone.
    @Test func anUnknownRawValueReadsAsTheMicrophone() throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let id = UUID()
        try h.store.createRecording(id: id, createdAt: Seeds.Dates.d, audioFileName: h.paths.newAudioFileName(for: id),
                                    source: .alwaysOn)
        let r = try h.recording(id)
        r.sourceRaw = "somethingNewer"
        #expect(r.source == .microphone)
        #expect(RecordingSource(rawValue: "somethingNewer") == nil)
    }
}
