import AppKit
import SwiftUI
import TranscribeCore
import TranscribeKit

/// "Open Ollama when Transcribe needs it?" on the main window (`model-providers.md` D23): asked once per app, when a
/// summary job passed over one of that app's models because its server was not running. Shown only while Transcribe is
/// the active app and nothing is being recorded or dictated; it waits otherwise. The answer is kept on this Mac.
///
/// The question comes up by itself, from a job, perhaps while the user is typing, so neither answer may come from
/// Return: each takes a click. Esc is Don't Open. A sheet, as `ClaudePairingAlert` explains (a SwiftUI alert gives
/// Return to a button).
struct ServerAppQuestion: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    @State private var appActive = NSApplication.shared.isActive

    private struct Asked: Identifiable {
        let kind: ServerKind
        let app: String
        var id: String { kind.rawValue }
    }

    func body(content: Content) -> some View {
        // Read here, in body, so the view follows the jobs; the binding only hands that value to the sheet.
        let asked = env.summaries?.serverAppQuestion.flatMap { kind in
            SummaryCopy.serverAppName(kind).map { Asked(kind: kind, app: $0) }
        }
        let shown = appActive && env.captureGate.owner == nil ? asked : nil
        return content
            .sheet(item: Binding(get: { shown }, set: { _ in })) { asked in
                Prompt(app: asked.app,
                       open: { env.summaries?.answerServerAppQuestion(.open) },
                       dontOpen: { env.summaries?.answerServerAppQuestion(.never) })
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                appActive = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                appActive = false
            }
    }

    private struct Prompt: View {
        let app: String
        let open: () -> Void
        let dontOpen: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(SummaryCopy.openAppTitle(app))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(SummaryCopy.openAppMessage(app))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(SummaryCopy.dontOpen, action: dontOpen)
                        .accessibilityIdentifier(AX.Summaries.openAppDeny)
                    Button(SummaryCopy.openWhenNeeded, action: open)
                        .accessibilityIdentifier(AX.Summaries.openAppAllow)
                }
                // Esc: Don't Open. Hidden, and out of the accessibility tree (the visible button is the one to use).
                .background {
                    Button("Cancel", action: dontOpen)
                        .keyboardShortcut(.cancelAction)
                        .hidden()
                        .accessibilityHidden(true)
                }
            }
            .padding(20)
            .frame(width: 420)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Summaries.openAppQuestion)
        }
    }
}
