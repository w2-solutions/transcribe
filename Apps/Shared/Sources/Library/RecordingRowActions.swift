import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The old Library rows' menu and VoiceOver actions (`recordingRowActions`) went with the old root at the swap
// (2026-12-16); the home's rows have their own (`TimelineRowView`, `MacTimelineRow`), which use this wording.

/// Menu wording: sentence case on the iPhone, macOS title case on the Mac (as the Mac's other menus are).
enum RecordingRowMenuCopy {
    static let rename = "Rename…"
    static let tagsPicker = "Tags…"
    static let share = "Share…"
    #if os(macOS)
    static let copyTranscript = "Copy Transcript"
    #else
    static let copyTranscript = "Copy transcript"
    #endif
}
