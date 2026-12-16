import SwiftUI

/// A footnote that opens in place (redesign of 2026-12-16, `settings-redesign.md`; boards S-*: "… counts towards your
/// iCloud storage. More"). 13 pt secondary on an 18 pt line, inset 4 (Mac 12 pt), the link in `accentText`. Two kinds:
///
/// - `MoreText(text, more:)`: the footnote ends with "More"; opening it adds `more` as a second paragraph, ending with
///   "Show less". The boards' Settings footnotes.
/// - `MoreText(text, collapsedLineLimit:)`: one long text cut to its first lines, with "More" under it only when it
///   was cut, and "Show less" when open.
///
/// The whole paragraph is the target (it toggles on a tap or click), so the small link never needs its own 44 pt.
/// For VoiceOver it is one button: the text, the value "collapsed" or "expanded", the hint "Shows more" or "Shows
/// less". `id` is its accessibility id.
public struct MoreText: View {
    let text: String
    let more: String?
    let collapsedLineLimit: Int?
    let moreTitle: String
    let lessTitle: String
    let id: String?

    @State private var isExpanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var cutHeight: CGFloat = 0
    private let a11y = DesignAccessibility()

    /// A footnote with "More" at its end that opens `more` under it.
    public init(_ text: String, more: String, moreTitle: String = "More", lessTitle: String = "Show less",
                id: String? = nil) {
        self.text = text; self.more = more; self.collapsedLineLimit = nil
        self.moreTitle = moreTitle; self.lessTitle = lessTitle; self.id = id
    }

    /// A long text shown in its first `collapsedLineLimit` lines, with "More" when it was cut.
    public init(_ text: String, collapsedLineLimit: Int, moreTitle: String = "More", lessTitle: String = "Show less",
                id: String? = nil) {
        self.text = text; self.more = nil; self.collapsedLineLimit = max(1, collapsedLineLimit)
        self.moreTitle = moreTitle; self.lessTitle = lessTitle; self.id = id
    }

    /// Whether the long text is longer than its first lines (heights measured at the same width; 1 pt of slack).
    static func isCut(fullHeight: CGFloat, cutHeight: CGFloat) -> Bool { fullHeight > cutHeight + 1 }

    private var canToggle: Bool {
        more != nil || isExpanded || Self.isCut(fullHeight: fullHeight, cutHeight: cutHeight)
    }

    public var body: some View {
        content
            .modifier(FootnoteFont())
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .onTapGesture { if canToggle { toggle() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityValue(canToggle ? (isExpanded ? "expanded" : "collapsed") : "")
            .accessibilityHint(canToggle ? (isExpanded ? "Shows less" : "Shows more") : "")
            .accessibilityAddTraits(canToggle ? .isButton : [])
            .accessibilityAction { if canToggle { toggle() } }
            .modifier(OptionalAccessibilityID(id: id))
    }

    @ViewBuilder
    private var content: some View {
        if let more {
            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text(text)
                    Text("\(more) \(link(lessTitle))")
                }
            } else {
                Text("\(text) \(link(moreTitle))")
            }
        } else if let limit = collapsedLineLimit {
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .lineLimit(isExpanded ? nil : limit)
                    .background(alignment: .topLeading) { measures(limit: limit) }
                if isExpanded || Self.isCut(fullHeight: fullHeight, cutHeight: cutHeight) {
                    link(isExpanded ? lessTitle : moreTitle)
                        .frame(minHeight: Self.linkHeight, alignment: .leading)
                }
            }
        }
    }

    /// The text whole and at its line limit, measured behind it at the same width.
    private func measures(limit: Int) -> some View {
        ZStack(alignment: .topLeading) {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            Text(text)
                .lineLimit(limit)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cutHeight = $0 }
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private func link(_ title: String) -> Text {
        Text(title).foregroundStyle(DS.Colour.accentText)
    }

    private var accessibilityText: String {
        guard let more, isExpanded else { return text }
        return "\(text) \(more)"
    }

    #if os(macOS)
    private static let linkHeight: CGFloat = 20
    #else
    private static let linkHeight: CGFloat = 28
    #endif

    private func toggle() {
        withAnimation(a11y.reduceMotion ? nil : .snappy) { isExpanded.toggle() }
    }
}

#Preview("More text") {
    VStack(alignment: .leading, spacing: 24) {
        MoreText("Transcripts, summaries, audio, speaker labels, tags and voice profiles sync through your private iCloud.",
                 more: "Audio moves on Wi-Fi as a compressed copy, about 15 MB an hour, and counts towards your iCloud storage.")
        MoreText("Nothing is deleted while this is on. Turning it off saves everything it kept as a recording. Every 3 hours, "
                 + "and after a break of an hour or more, it saves a recording and carries on. Recordings saved while "
                 + "Transcribe is in the background are transcribed when you open it.",
                 collapsedLineLimit: 2)
    }
    .padding(16)
    .screenBackground()
}
