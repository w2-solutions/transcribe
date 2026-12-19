#if os(macOS)
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Mac: Choose Span… from the always-on panel (issue #109, approved by Liam 2026-12-19). Two pickers, From and To,
/// within what the buffer holds (`AlwaysOnController.spanBounds`), a note with how much sound the span holds (and that
/// a span over 3 hours is saved as several recordings, `SpanPlanner.parts`), Cancel (Esc) and Save. Saving is
/// `save(.span(from:to:))`, the same path as the buttons; its toast shows in the panel.
struct AlwaysOnSpanSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var from = Date()
    @State private var to = Date()
    @State private var didSetUp = false

    var body: some View {
        let alwaysOn = env.alwaysOn
        let bounds = alwaysOn.spanBounds ?? (Date() ... Date())
        let seconds = alwaysOn.spanAudioSeconds(from: from, to: to)
        let canSave = to > from && seconds + 1e-9 >= AlwaysOnBuffer.minSaveAudio && !alwaysOn.isSaving
        VStack(alignment: .leading, spacing: 12) {
            Text(AlwaysOnCopy.spanTitle)
                .font(DS.Typo.panelTitle)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            DatePicker(AlwaysOnCopy.spanFrom, selection: $from, in: bounds,
                       displayedComponents: [.date, .hourAndMinute])
                .accessibilityIdentifier(AX.AlwaysOn.spanFrom)
            DatePicker(AlwaysOnCopy.spanTo, selection: $to, in: bounds,
                       displayedComponents: [.date, .hourAndMinute])
                .accessibilityIdentifier(AX.AlwaysOn.spanTo)
            Text(AlwaysOnCopy.spanNote(audioSeconds: seconds))
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.AlwaysOn.spanNote)
            HStack {
                Spacer()
                Button(AlwaysOnCopy.spanCancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AX.AlwaysOn.spanCancel)
                Button(AlwaysOnCopy.spanSave) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .accessibilityIdentifier(AX.AlwaysOn.spanSave)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            guard !didSetUp else { return }
            didSetUp = true
            alwaysOn.refreshBuffer()
            if let b = alwaysOn.spanBounds {
                // Starts as the last hour (or all of it when it holds less), the most common span to widen.
                to = b.upperBound
                from = max(b.lowerBound, b.upperBound.addingTimeInterval(-3600))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.AlwaysOn.spanSheet)
    }

    private func save() {
        let (start, end) = (from, to)
        guard end > start else { return }
        dismiss()
        Task { await env.alwaysOn.save(.span(from: start, to: end)) }
    }
}
#endif
