import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Recording window (redesign §3.6): the shared `RecordingView` in its own single window (420 × 540 by default,
/// at least 380 × 440, no title bar), so the library stays usable while recording. Closing the window (or the view's
/// Hide button) only hides it; the recording keeps running and the main window's toolbar live strip brings it back.
/// Since the redesign of 2026-12-16 (tranche 2.8, board R-Mac-Recording) the whole window is the dark recording ground,
/// title-bar strip included, in light mode too: `RecordingView` paints its own content dark and this fills the window.
/// Since the glass build of 2026-12-19 it shows only after Pop Out, or for a start from the shortcut, the menu bar item
/// or a call prompt (`MacRecordingStarter`, `recording-in-place.md`); a start from inside the app shows in the main
/// window's detail pane, and "Show in Transcribe" here moves the recording there.
struct MacRecordingWindow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @Environment(MacSelection.self) private var selection
    @Environment(MacWindowOpener.self) private var opener
    @Environment(MacRecordingStarter.self) private var starter
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        RecordingView(placement: .window)
            // "Show in Transcribe" (board M-PopOut): the recording moves into the main window's detail pane.
            .environment(\.recordingShowInApp, { starter.showInApp() })
            .frame(minWidth: 380, minHeight: 440)
            .containerBackground(RecordingDarkPalette.background, for: .window)
            .accessibilityIdentifier(AX.Mac.recordingWindow)
            // The shared view finishes with `showTranscript`; on the Mac that selects the recording in the list.
            .onChange(of: router.path) { _, path in
                if case .transcript(let id)? = path.first, path.count == 1 {
                    selection.showLibraryRecording(id)
                    router.path = []
                }
            }
            .onAppear {
                router.isRecordingPresented = true
                opener.fill(open: openWindow, dismiss: dismissWindow)
            }
            .onDisappear { router.isRecordingPresented = false }
    }
}
