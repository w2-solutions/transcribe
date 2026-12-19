import SwiftUI

// The glass build of 2026-12-19 (boards Main, S-Mac-Overview, P-Home; the boards' kit `glass.css`). Every screen
// draws Liquid Glass through the wrappers in this file, `GlassToolbar.swift` and `GlassControls.swift`, never with a
// raw `glassEffect` call in new code. Glass is for the floating control layer only (sidebar, inspector, toolbar
// groups, search field, player, toasts); words sit on plain surfaces (`paneSurface`, `surfaceCard`, `ListCard`).
// Each wrapper uses one glass form the repo already had, named in its doc comment.

/// Sizes shared by the glass layer.
public enum GlassMetrics {
    /// A floating panel's corner radius (sheets, floating cards).
    public static let panelRadius: CGFloat = 20
    /// A toolbar group, the record capsule and the search field: 36 pt on the Mac, 44 pt on the iPhone.
    #if os(macOS)
    public static let groupHeight: CGFloat = 36
    #else
    public static let groupHeight: CGFloat = 44
    #endif
    /// The gap between the window's edge (or the sidebar) and the top bar's controls.
    public static let barInset: CGFloat = 12
    /// The Mac's top bar: the content under it starts this far down.
    public static let topBarHeight: CGFloat = 52
    /// The sidebar's and the inspector's own corner radius (the boards' 16).
    public static let sidebarRadius: CGFloat = 16
    /// How far `GlassSidebar` sits in from the window's edge.
    public static let sidebarInset: CGFloat = 8
}

public extension View {
    /// Floating glass panel: `.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))`
    /// (the form of `CallPromptPanel`). For the sidebar, the inspector and floating cards. Padding first.
    func glassPanel(radius: CGFloat = GlassMetrics.panelRadius) -> some View {
        glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Floating glass capsule: `.glassEffect(.regular, in: .capsule)` (the form of `Toast`), or
    /// `.glassEffect(.regular.interactive(), in: .capsule)` (the form of `GlassCapsuleButton`) when `interactive`.
    /// Padding first.
    @ViewBuilder func glassCapsule(interactive: Bool = false) -> some View {
        if interactive {
            glassEffect(.regular.interactive(), in: .capsule)
        } else {
            glassEffect(.regular, in: .capsule)
        }
    }

    /// Floating glass disc: `.glassEffect(.regular.interactive(), in: .circle)` (the form of `GlassCircleButton`), or
    /// `.glassEffect(.regular, in: .circle)` when not `interactive`. Frame first.
    @ViewBuilder func glassDisc(interactive: Bool = true) -> some View {
        if interactive {
            glassEffect(.regular.interactive(), in: .circle)
        } else {
            glassEffect(.regular, in: .circle)
        }
    }

    /// The ground with a soft cool tint (cyan top left, purple bottom left, a little accent top right), so glass
    /// floating over it has something to bend. Replaces `screenBackground()` on roots that float glass. Plain
    /// colours, no glass; it also hides the scroll content background, as `screenBackground()` does.
    func glassWash() -> some View { modifier(GlassWash()) }

    /// The same wash behind a small opaque piece of a `glassWash()` screen, lined up with the screen's, so the piece
    /// hides what scrolls under it and still cannot be seen (the Mac timeline's pinned headings). Outside a
    /// `glassWash()` it is the plain ground.
    func glassWashSlice() -> some View { modifier(GlassWashSlice()) }

    /// The PLAIN pane words sit on (the boards' white transcript pane): `DS.Colour.surface`, clipped to a continuous
    /// rounded rectangle, with a 1 pt hairline. Not glass.
    func paneSurface(radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(DS.Colour.surface)
            .clipShape(shape)
            .overlay { shape.strokeBorder(DS.Colour.divider, lineWidth: 1) }
    }
}

extension EnvironmentValues {
    /// Where the nearest `glassWash()` is drawn, in global coordinates, for `glassWashSlice()`.
    @Entry fileprivate var glassWashFrame: CGRect?
}

private struct GlassWash: ViewModifier {
    @State private var frame: CGRect?

    func body(content: Content) -> some View {
        content
            .environment(\.glassWashFrame, frame)
            .scrollContentBackground(.hidden)
            .background {
                GlassWashBackground()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
                    .ignoresSafeArea()
            }
    }
}

private struct GlassWashSlice: ViewModifier {
    @Environment(\.glassWashFrame) private var wash

    func body(content: Content) -> some View {
        content.background {
            if let wash {
                Color.clear
                    .overlay(alignment: .topLeading) {
                        GlassWashBackground()
                            .frame(width: wash.width, height: wash.height)
                            // Moved as it is drawn, so scrolling lays nothing out again.
                            .visualEffect { drawing, proxy in
                                let own = proxy.frame(in: .global)
                                return drawing.offset(x: wash.minX - own.minX, y: wash.minY - own.minY)
                            }
                    }
                    .clipped()
                    .allowsHitTesting(false)
            } else {
                DS.Colour.ground
            }
        }
    }
}

/// `glassWash()`'s drawing: the ground under three radial tints that fade to nothing.
private struct GlassWashBackground: View {
    var body: some View {
        ZStack {
            DS.Colour.ground
            RadialGradient(colors: [DS.Colour.washCyan, DS.Colour.washCyan.opacity(0)],
                           center: UnitPoint(x: 0.06, y: 0.12), startRadius: 0, endRadius: 420)
            RadialGradient(colors: [DS.Colour.washPurple, DS.Colour.washPurple.opacity(0)],
                           center: UnitPoint(x: 0.04, y: 0.92), startRadius: 0, endRadius: 400)
            RadialGradient(colors: [DS.Colour.washBlue, DS.Colour.washBlue.opacity(0)],
                           center: UnitPoint(x: 1, y: 0), startRadius: 0, endRadius: 460)
        }
        .accessibilityHidden(true)
    }
}

/// The Mac window's sidebar surface (board Main): a glass panel (`glassPanel`, radius 16) over a 55 % `surface`
/// underlay, inset 8 pt from the window's edge. The caller sets the width from outside (the panel is that width less
/// the two insets) and puts its rows inside; the content is laid out from the top leading corner and fills the panel.
/// Sets no accessibility id or container of its own, so the ids inside are never folded into it.
public struct GlassSidebar<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { GlassUnderlay(radius: GlassMetrics.sidebarRadius) }
            .glassPanel(radius: GlassMetrics.sidebarRadius)
            .padding(GlassMetrics.sidebarInset)
    }
}

/// The inspector's surface (board Main, right column): the same glass panel over the same underlay as `GlassSidebar`,
/// with NO outer inset: the caller sets its width and the gaps round it. The content fills the panel from the top
/// leading corner. Sets no accessibility id or container of its own.
public struct GlassInspector<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { GlassUnderlay(radius: GlassMetrics.sidebarRadius) }
            .glassPanel(radius: GlassMetrics.sidebarRadius)
    }
}

/// The plain 55 % surface inside a glass sidebar or inspector.
private struct GlassUnderlay: View {
    let radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(DS.Colour.glassUnderlay)
            .accessibilityHidden(true)
    }
}

#Preview("Glass surfaces") {
    HStack(spacing: 0) {
        GlassSidebar {
            VStack(alignment: .leading, spacing: 8) {
                InspectorSectionHeading("Library")
                Text("Recordings").font(.system(size: 13, weight: .semibold))
                Text("People").font(.system(size: 13, weight: .medium))
            }
            .padding(14)
        }
        .frame(width: 232)
        VStack(alignment: .leading, spacing: 8) {
            Text("Site handover with Karan").font(.system(size: 22, weight: .bold))
            Text("Yesterday 4:10 pm · 42 min · Microphone and Mac audio")
                .font(.system(size: 12)).foregroundStyle(DS.Colour.secondary)
            Spacer()
            Text("0:06 / 42:10").font(.system(size: 12)).padding(.horizontal, 16).frame(height: 36).glassCapsule()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .paneSurface()
        .padding(.vertical, 8)
        GlassInspector {
            VStack(alignment: .leading, spacing: 8) {
                InspectorSectionHeading("Decisions")
                Text("Handover on Thursday, not Friday.").font(.system(size: 13))
            }
            .padding(12)
        }
        .frame(width: 260)
        .padding(8)
    }
    .frame(width: 900, height: 420)
    .glassWash()
}

#Preview("Glass shapes") {
    VStack(spacing: 16) {
        Text("A floating card").padding(16).glassPanel()
        Text("Moment marked 0:14").padding(.horizontal, 16).frame(height: 36).glassCapsule()
        Text("Copy").padding(.horizontal, 16).frame(height: 36).glassCapsule(interactive: true)
        Image(systemName: "ellipsis").frame(width: 44, height: 44).glassDisc()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .glassWash()
}
