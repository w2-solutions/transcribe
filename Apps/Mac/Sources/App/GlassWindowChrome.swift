import AppKit
import SwiftUI

/// The glass windows' frame (boards Main and S-Mac-*): no drawn title bar, the content up to the window's top edge, and
/// the close, minimise and zoom buttons inside the sidebar's panel. The window keeps its title for the Window menu,
/// Mission Control and VoiceOver.
///
/// An empty unified toolbar is what moves the three buttons: AppKit then centres them in a 52 pt strip
/// (`GlassMetrics.topBarHeight`), on one line with the top bar, instead of in the window's corner.
struct GlassWindowChrome: ViewModifier {
    /// The room the three buttons take from the window's leading edge; what starts there leaves it free. The zoom
    /// button ends 79 pt in, and the top bar's first control keeps 12 pt from it, as it does from the sidebar's edge.
    static let buttonsWidth: CGFloat = 91

    func body(content: Content) -> some View {
        content
            .ignoresSafeArea(.container, edges: .top)
            .background { GlassWindowReader().frame(width: 0, height: 0).accessibilityHidden(true) }
    }
}

private struct GlassWindowReader: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Reader() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Reader)?.apply() }

    private final class Reader: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            // SwiftUI sets its own title bar up as the window first opens: once more after that.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            guard let window else { return }
            if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
            if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
            if window.toolbar == nil {
                let toolbar = NSToolbar(identifier: "glass")
                toolbar.allowsUserCustomization = false
                window.toolbar = toolbar
            }
            if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
        }
    }
}
