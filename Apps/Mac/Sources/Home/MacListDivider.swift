import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The divider between the list (recordings or people) and the pane on its right (2026-12-18, Liam: "adjustable by a
/// human clicking and dragging the divider"). A drag sets the list's width, kept per Mac when it ends
/// (`AppSettings.macListWidth`); a double-click puts it back. Recordings and People share one width. The grip shows
/// under the pointer; at rest the panes' own edges are the line (glass build).
struct MacListDivider: View {
    /// The room the list and the pane share.
    let available: CGFloat

    @Environment(AppEnvironment.self) private var env
    @State private var home = MacHomeState.shared
    @State private var hovered = false
    /// The list's width when the drag began.
    @State private var start: CGFloat?

    static let thickness: CGFloat = 12

    /// The width to draw: the one being dragged, else the kept one, within the room there is now. The kept one is
    /// never changed by a small window.
    @MainActor static func width(env: AppEnvironment, available: CGFloat) -> CGFloat {
        clamp(MacHomeState.shared.draggedListWidth ?? env.settings.macListWidth, available: available)
    }

    private static func clamp(_ width: CGFloat, available: CGFloat) -> CGFloat {
        let most = max(MacHomeMetrics.listMinWidth, available - thickness - MacHomeMetrics.paneMinWidth)
        return min(max(width, MacHomeMetrics.listMinWidth), most)
    }

    var body: some View {
        let width = Self.width(env: env, available: available)
        Capsule()
            .fill(DS.Colour.ink.opacity(hovered || start != nil ? 0.45 : 0))
            .frame(width: 4, height: 40)
            .frame(width: Self.thickness)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .onHover { hovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let from = start ?? width
                        if start == nil { start = from }
                        home.draggedListWidth = Self.clamp(from + value.translation.width, available: available)
                    }
                    .onEnded { _ in
                        if let dragged = home.draggedListWidth { env.settings.macListWidth = dragged }
                        home.draggedListWidth = nil
                        start = nil
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                env.settings.macListWidth = AppSettings.macListWidthDefault
            })
            .help("Drag to resize. Double-click to reset.")
            .accessibilityElement()
            .accessibilityLabel("List width")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 20 : -20
                env.settings.macListWidth = Self.clamp(width + step, available: available)
            }
            .accessibilityIdentifier(AX.MacHome.listDivider)
    }
}
