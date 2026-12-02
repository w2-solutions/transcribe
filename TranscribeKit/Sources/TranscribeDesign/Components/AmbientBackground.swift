import SwiftUI

public struct AmbientBackground: View {
    /// The recording screen's ground (and nowhere else): plain `ground` with one soft peach bloom low on the screen,
    /// 280 pt at 0.40 (×0.4 in dark mode), blur 80, placed proportionally (mockup offsets ÷ 390×844). The teal and
    /// lavender blobs went with the redesign: content screens sit on the plain ground. `drift`: ±12 pt over 20 s
    /// unless Reduce Motion. drawingGroup(), ignoresSafeArea, allowsHitTesting(false), accessibilityHidden.
    let drift: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drifted = false

    public init(drift: Bool = false) { self.drift = drift }

    public var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let k = colorScheme == .dark ? 0.4 : 1.0
            let d: CGFloat = drifted ? 12 : 0
            ZStack {
                DS.Colour.ground
                Circle().fill(DS.Colour.Blob.peach).frame(width: 280, height: 280)
                    .opacity(0.40 * k).blur(radius: 80)
                    .position(x: w * 180 / 390 + d * 0.5, y: h * 824 / 844 - d)
            }
            .frame(width: w, height: h)
            .clipped()
            .drawingGroup()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard drift, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 20).repeatForever(autoreverses: true)) { drifted = true }
        }
    }
}

#Preview("Ambient background") { AmbientBackground(drift: true) }
