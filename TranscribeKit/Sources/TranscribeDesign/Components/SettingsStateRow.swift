import SwiftUI

/// A Settings row with its state under the title (redesign of 2026-12-16, `settings-redesign.md`; boards
/// S-iPhone-Settings and S-Mac-Overview): "iCloud" / "On · Up to date", the state in amber when it is a problem.
///
/// SKELETON (workstream 0.3): tranche 1.10 draws it as the boards do. (The kit's row model is `SettingsOverviewRow`.)
public struct SettingsStateRow: View {
    let systemImage: String?
    let title: String
    let state: String
    let isProblem: Bool
    let showsChevron: Bool

    public init(systemImage: String? = nil, title: String, state: String, isProblem: Bool = false,
                showsChevron: Bool = true) {
        self.systemImage = systemImage; self.title = title; self.state = state; self.isProblem = isProblem
        self.showsChevron = showsChevron
    }

    public var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(DS.Colour.accent)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(DS.Colour.ink)
                Text(state)
                    .font(.footnote)
                    .foregroundStyle(isProblem ? DS.Colour.warningText : DS.Colour.secondary)
            }
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .foregroundStyle(DS.Colour.chevron)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}
