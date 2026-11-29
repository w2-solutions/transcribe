import AppKit
import SwiftUI
import Testing
import TranscribeDesign

/// The Mac dictation HUD sizes its panel from its content's measured size; `NaturalSizeLayout` must measure what is
/// drawn, including text that wraps because a frame caps its width.
@MainActor @Suite struct NaturalSizeLayoutTests {
    static let wrapping = String(repeating: "testing the transcription app on this Mac ", count: 4)
    static let short = "Listening…"

    /// The HUD capsule's shape: an icon; a column capped at 340 with a title, a detail line and up to two lines of
    /// live text; the level bars; inside a capsule capped at 440.
    static func capsule(_ text: String) -> some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("Listening…").font(.headline).lineLimit(1)
                Text("Press fn ⇧ X to paste · esc cancels").font(.footnote).lineLimit(2)
                Text(text).font(.footnote).lineLimit(2)
            }
            .frame(minWidth: 180, maxWidth: 340, alignment: .leading)
            Color.clear.frame(width: 58, height: 24)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minWidth: 280, maxWidth: 440, minHeight: 56)
    }

    static func size(_ view: some View) -> CGSize { NSHostingView(rootView: view).fittingSize }

    /// What the capsule draws when it is given `width`.
    static func drawn(_ text: String, width: CGFloat) -> CGSize { size(capsule(text).frame(width: width)) }

    @Test func wrappedTextIsMeasuredAtTheHeightItIsDrawn() {
        let measured = Self.size(NaturalSizeLayout { Self.capsule(Self.wrapping) })
        #expect(measured.width == 440)
        #expect(measured == Self.drawn(Self.wrapping, width: measured.width))
    }

    /// The old measure, for contrast: the ideal size counts the wrapped text as one line, so a panel sized from it is
    /// shorter than the capsule.
    @Test func fixedSizeMeasuresWrappedTextAsOneLine() {
        let fixed = Self.size(Self.capsule(Self.wrapping).fixedSize())
        let drawn = Self.drawn(Self.wrapping, width: fixed.width)
        #expect(fixed.width == drawn.width)
        #expect(fixed.height < drawn.height)
    }

    @Test func contentThatFitsOnOneLineMeasuresAsBefore() {
        let measured = Self.size(NaturalSizeLayout { Self.capsule(Self.short) })
        #expect(measured == Self.size(Self.capsule(Self.short).fixedSize()))
        #expect(measured == Self.drawn(Self.short, width: measured.width))
    }
}
