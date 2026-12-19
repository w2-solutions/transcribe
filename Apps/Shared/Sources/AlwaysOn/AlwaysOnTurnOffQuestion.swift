import SwiftUI
import TranscribeCore
import TranscribeKit

/// The question asked when always-on is turned off while its buffer holds sound that isn't saved and Keep going is off
/// (issue #109, approved by Liam 2026-12-19): "Always-on holds 3 h 20 min of sound that isn't saved." with Keep Until
/// It Expires (the default), Delete Now and Cancel. Every place that turns always-on off asks it: Settings → Always-on,
/// the panel and (through an `NSAlert`, `MacMenuBar`) the Mac menu bar item. The ⋯ menu on Recordings only opens the
/// panel while always-on is on, so it asks there.
///
/// `held` is the sound the question names (`AlwaysOnController.turnOffQuestionSeconds()`); setting it asks, and the
/// modifier sets it back to nil when the question closes. Cancel changes nothing.
struct AlwaysOnTurnOffQuestion: ViewModifier {
    @Binding var held: TimeInterval?
    let window: AlwaysOnWindow
    let onChoice: (AlwaysOnOffChoice) -> Void
    /// The last value asked about, so the title does not change while the dialog animates away.
    @State private var shown: TimeInterval = 0

    func body(content: Content) -> some View {
        content
            .onChange(of: held) { _, new in
                if let new { shown = new }
            }
            .confirmationDialog(AlwaysOnCopy.offQuestionTitle(heldSeconds: held ?? shown),
                                isPresented: Binding(get: { held != nil }, set: { if !$0 { held = nil } }),
                                titleVisibility: .visible) {
                Button(AlwaysOnCopy.offKeep) {
                    held = nil
                    onChoice(.keep)
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier(AX.AlwaysOn.offKeep)
                Button(AlwaysOnCopy.offDelete, role: .destructive) {
                    held = nil
                    onChoice(.delete)
                }
                .accessibilityIdentifier(AX.AlwaysOn.offDelete)
                Button(AlwaysOnCopy.offCancel, role: .cancel) { held = nil }
                    .accessibilityIdentifier(AX.AlwaysOn.offCancel)
            } message: {
                Text(AlwaysOnCopy.offQuestionMessage(window: window))
                    .accessibilityIdentifier(AX.AlwaysOn.offQuestion)
            }
    }
}

extension View {
    /// Asks the turn-off question while `held` is set (see `AlwaysOnTurnOffQuestion`).
    func alwaysOnTurnOffQuestion(_ held: Binding<TimeInterval?>, window: AlwaysOnWindow,
                                 onChoice: @escaping (AlwaysOnOffChoice) -> Void) -> some View {
        modifier(AlwaysOnTurnOffQuestion(held: held, window: window, onChoice: onChoice))
    }
}
