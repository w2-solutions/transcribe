import SwiftUI

/// The share sheet's "They get" control (redesign of 2026-12-16, `contact-sharing.md` "The share sheet"; board
/// SH-iPhone-ShareSheet): one segmented control, "Summary", "Transcript", "Audio" (the app maps the index to
/// `ShareLevel`).
///
/// SKELETON (workstream 0.3): the system segmented picker; tranche 1.10 draws it as the board does.
public struct LevelSegmentedControl: View {
    let label: String
    let options: [String]
    @Binding var selection: Int

    public init(_ label: String = "What they get", options: [String], selection: Binding<Int>) {
        self.label = label; self.options = options; self._selection = selection
    }

    public var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options.indices, id: \.self) { i in
                Text(options[i]).tag(i)
            }
        }
        .pickerStyle(.segmented)
    }
}
