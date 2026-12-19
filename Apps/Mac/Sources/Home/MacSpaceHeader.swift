import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The chosen space's header, above its recordings or its people (2026-12-18, Liam: "a space as its own page? or a
/// hybrid?"; the hybrid: the sidebar stays, and choosing a space shows this). Its name, "Space Settings" (the space's page in
/// its sheet), and "1 recording · 2 people", each going to that list. Nothing shows for All or No space.
struct MacSpaceHeader: View {
    @Environment(AppEnvironment.self) private var env
    @Query private var folders: [Folder]
    @Query private var recordings: [Recording]
    @Query private var profiles: [VoiceProfile]
    @State private var home = MacHomeState.shared

    var body: some View {
        if let id = env.settings.spaceSelection.spaceID,
           let space = Spaces.items(folders).first(where: { $0.id == id }) {
            let people = profiles.count { !$0.isMe && $0.hasTag(id) }
            VStack(alignment: .leading, spacing: 2) {
                // Centred: the pill's middle on the middle of the name's capitals (on one baseline it hung 3.5 pt low).
                HStack(alignment: .center, spacing: 8) {
                    Text(space.name)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button { home.spaceDetail = id } label: {
                        Label("Space Settings", systemImage: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DS.Colour.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(DS.Colour.neutralFill))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Choose what goes in \(space.name), who can see it, or rename it")
                    .accessibilityLabel("\(space.name) settings")
                    .accessibilityIdentifier(AX.MacHome.spaceSettings)
                }
                HStack(spacing: 5) {
                    link(Spaces.recordingsText(recordings.count { $0.spaceID == id }), to: .recordings)
                    Text("·").foregroundStyle(DS.Colour.secondary)
                    link(Spaces.peopleText(people), to: .people)
                }
                .font(.system(size: 12))
            }
            // The rows' words' column: the name over the headings and titles, the pill's edge over the counts and tags.
            .padding(.horizontal, MacHomeMetrics.listTextInset)
            .padding(.top, 2)
            .padding(.bottom, 12)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.MacHome.spaceHeader)
        }
    }

    /// Accent where it leads to the other list; plain for the one that shows.
    private func link(_ text: String, to pane: MacHomePane) -> some View {
        Button(text) { home.show(pane) }
            .buttonStyle(.plain)
            .foregroundStyle(home.pane == pane ? DS.Colour.secondary : DS.Colour.accent)
            .allowsHitTesting(home.pane != pane)
    }
}
