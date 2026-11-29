import SwiftUI
import TranscribeDesign
import TranscribeKit

/// Always-on's chip in the Mac sidebar, above the privacy line, while the setting is on (design §11): an ear in ink
/// (never the record colour, and never pulsing) and the status line ("Listening · last 48 min"). A click opens the
/// panel (`AlwaysOnPanel`) in a popover; while it is open the main window's toast host stays quiet, since the panel
/// shows its own (`MacSelection.alwaysOnPanelOpen`). The flag is cleared when the chip goes (always-on turned off, the
/// sidebar collapsed, the window closed) and by `MacSidebar` when always-on turns off, never left to the popover's
/// binding: a popover whose anchor leaves the view tree may never write it back.
struct AlwaysOnSidebarChip: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection

    var body: some View {
        @Bindable var selection = selection
        let line = env.alwaysOn.statusText
        Button { selection.alwaysOnPanelOpen = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "ear").font(.system(size: 10, weight: .bold))
                Text(line)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(DS.Colour.ink)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule(style: .continuous).fill(DS.Colour.neutralFill))
            .frame(minHeight: DS.Space.hit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .help(line)
        .popover(isPresented: $selection.alwaysOnPanelOpen, arrowEdge: .trailing) {
            AlwaysOnPanel(onOpen: { id in
                if selection.sidebar == .voices { selection.sidebar = .all }
                selection.recording = id
            })
        }
        .accessibilityLabel(line)
        .accessibilityValue(line)
        .accessibilityHint("Shows always-on listening")
        .accessibilityIdentifier(AX.Mac.sidebarAlwaysOn)
        .onDisappear { selection.alwaysOnPanelOpen = false }
    }
}
