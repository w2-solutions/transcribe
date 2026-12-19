import SwiftUI
import TranscribeDesign
import TranscribeKit

/// The Mac transcript pane of the glass build (2026-12-19; boards Main, M-Transcript-Info, M-Transcript-Chat): a
/// `GlassMetrics.topBarHeight` strip whose trailing end holds the transcript's toolbar groups (Share, Copy, ⋯, then
/// the inspector toggle; `MacTopBar` draws the record control and search over the same strip's leading part, and
/// keeps `MacHomeMetrics.toolbarReserve` free for these), then the transcript on a plain white surface
/// (`paneSurface`) and, while `showsInspector`, the glass inspector beside it, `MacHomeLayout.inspectorWidth` wide.
/// With `overlaysInspector` (a window too narrow for the inspector beside the transcript) the inspector floats over
/// the pane's trailing edge instead of taking room from it.
///
/// It draws its own gaps: `gap` between the pane and the inspector, and at the trailing and bottom window edges
/// (`GlassInspector` has no outer inset). It sets no accessibility id and no window background (the wash is the
/// root's). The player stays inside `content`, a floating capsule in the white pane's bottom safe area.
struct MacTranscriptPaneLayout<Toolbar: View, Content: View, Inspector: View>: View {
    let showsInspector: Bool
    let overlaysInspector: Bool
    let toolbar: Toolbar
    let content: Content
    let inspector: Inspector

    init(showsInspector: Bool, overlaysInspector: Bool = false, @ViewBuilder toolbar: () -> Toolbar,
         @ViewBuilder content: () -> Content, @ViewBuilder inspector: () -> Inspector) {
        self.showsInspector = showsInspector
        self.overlaysInspector = overlaysInspector
        self.toolbar = toolbar()
        self.content = content()
        self.inspector = inspector()
    }

    /// The gap between the pane and the inspector, and at the window's trailing and bottom edges.
    static var gap: CGFloat { GlassMetrics.sidebarInset }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                toolbar
            }
            .padding(.trailing, GlassMetrics.barInset)
            .frame(height: GlassMetrics.topBarHeight)
            // Above the pane for clicks: its scroll view reaches up under this strip (clipping stops the drawing, not the
            // clicks) and took every click on Share, Copy, ⋯ and the toggle (Liam, 2026-12-19).
            .zIndex(1)
            HStack(spacing: Self.gap) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .paneSurface()
                    .overlay(alignment: .trailing) {
                        if showsInspector, overlaysInspector {
                            inspectorPanel.padding(Self.gap)
                        }
                    }
                if showsInspector, !overlaysInspector {
                    inspectorPanel
                }
            }
            .padding(.trailing, Self.gap)
            .padding(.bottom, Self.gap)
        }
    }

    private var inspectorPanel: some View {
        GlassInspector { inspector }
            .frame(width: MacHomeLayout.inspectorWidth)
    }
}

extension View {
    /// This view as the content of a `MacTranscriptPaneLayout`.
    func macTranscriptPane<Toolbar: View, Inspector: View>(
        showsInspector: Bool, overlaysInspector: Bool = false, @ViewBuilder toolbar: () -> Toolbar,
        @ViewBuilder inspector: () -> Inspector
    ) -> some View {
        MacTranscriptPaneLayout(showsInspector: showsInspector, overlaysInspector: overlaysInspector, toolbar: toolbar,
                                content: { self }, inspector: inspector)
    }
}
