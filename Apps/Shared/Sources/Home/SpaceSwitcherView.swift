import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The space switcher as Recordings and People use it (redesign of 2026-12-16; boards Main, A2-Mac, P-iPhone-People;
/// `spaces.md` "The space switcher"): All, then the spaces in order, then (Recordings only) "+". The choice is kept in
/// `AppSettings.selectedSpaceID` (per device, nil is All).
///
/// SKELETON (workstream 0.3; tranche 2.1 owns it; the component is tranche 1.10's): reads the spaces and keeps the
/// choice; "+" calls `onNew`.
struct SpaceSwitcherView: View {
    @Environment(AppEnvironment.self) private var env
    @Query private var folders: [Folder]

    private let showsNewButton: Bool
    private let onNew: () -> Void

    init(showsNewButton: Bool = false, onNew: @escaping () -> Void = {}) {
        self.showsNewButton = showsNewButton
        self.onNew = onNew
    }

    var body: some View {
        let spaces = Spaces.items(folders)
        SpaceSwitcher(items: spaces.map { SpaceSwitcher.Item(id: $0.id, name: $0.name) },
                      selection: Spaces.validSelection(env.settings.selectedSpaceID, in: spaces),
                      showsNewButton: showsNewButton,
                      onSelect: { env.settings.selectedSpaceID = $0 },
                      onNew: onNew)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Spaces.switcher)
    }
}
