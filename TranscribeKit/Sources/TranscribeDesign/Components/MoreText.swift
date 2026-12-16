import SwiftUI

/// A footnote with "More" that opens the rest in place (redesign of 2026-12-16, `settings-redesign.md`; boards S-*).
///
/// SKELETON (workstream 0.3): tranche 1.10 draws it as the boards do.
public struct MoreText: View {
    let text: String
    let more: String
    @State private var isExpanded = false

    public init(_ text: String, more: String) {
        self.text = text; self.more = more
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
            if isExpanded {
                Text(more)
            } else {
                Button("More") { isExpanded = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.Colour.accent)
            }
        }
        .font(.footnote)
        .foregroundStyle(DS.Colour.secondary)
    }
}
