import SwiftUI

/// The share sheet's "They get" control (redesign of 2026-12-16, `contact-sharing.md` "The share sheet"; board
/// SH-iPhone-ShareSheet; also the invite screen's "Karan gets"): one segmented control, "Summary", "Transcript",
/// "Audio" (the app maps the index to `ShareLevel`), and under it one line saying what the chosen level gives
/// ("The transcript and summary. Not the audio.", 13 pt secondary, 4 in).
///
/// Drawn as `CompactSegmentedControl` at its `.regular` size, each segment an equal share of the width. Disabled (sync
/// off) it dims with `.disabled(true)`. The "They get" heading above it is the caller's (`SectionHeading(style: .list)`).
public struct LevelSegmentedControl: View {
    let label: String
    let options: [String]
    @Binding var selection: Int
    let explanations: [String]
    let id: String?
    let optionIDs: [String]
    let accessibilityValues: [String]
    let explanationID: String?

    /// - Parameters:
    ///   - label: what VoiceOver calls the control ("What they get").
    ///   - options: the segments' titles ("Summary", "Transcript", "Audio").
    ///   - selection: the chosen index.
    ///   - explanations: one line per option, shown under the control for the chosen one; empty for none.
    ///   - id: `AX.Share.level`; its value is `accessibilityValues[selection]` (else the title).
    ///   - optionIDs: one id per option (`AX.Share.levelOption("summary")`, …).
    ///   - accessibilityValues: one value per option (`summary`, `transcript`, `audio`).
    ///   - explanationID: the line's id (`AX.Share.levelLine`).
    public init(_ label: String = "What they get", options: [String], selection: Binding<Int>,
                explanations: [String] = [], id: String? = nil, optionIDs: [String] = [],
                accessibilityValues: [String] = [], explanationID: String? = nil) {
        self.label = label; self.options = options; self._selection = selection
        self.explanations = explanations; self.id = id; self.optionIDs = optionIDs
        self.accessibilityValues = accessibilityValues; self.explanationID = explanationID
    }

    /// The `i`th entry of `list`, or nil past its end.
    static func entry(_ list: [String], _ i: Int) -> String? { list.indices.contains(i) ? list[i] : nil }

    public var body: some View {
        let titles: [String] = options
        let ids: [String] = optionIDs
        let values: [String] = accessibilityValues
        let optionID: ((Int) -> String)? = ids.isEmpty ? nil : { (i: Int) -> String in Self.entry(ids, i) ?? "" }
        let indices: [Int] = Array(titles.indices)
        VStack(alignment: .leading, spacing: 10) {
            CompactSegmentedControl(label, options: indices, selection: $selection,
                                    title: { (i: Int) -> String in Self.entry(titles, i) ?? "" },
                                    size: .regular, fillsWidth: true, id: id, optionID: optionID,
                                    valueText: { (i: Int) -> String in Self.entry(values, i) ?? Self.entry(titles, i) ?? "" })
            if let line = Self.entry(explanations, selection) {
                Text(line)
                    .modifier(ExplanationFont())
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .modifier(OptionalAccessibilityID(id: explanationID))
            }
        }
    }
}

private struct ExplanationFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 12))
        #else
        content.font(DS.Typo.meta)
        #endif
    }
}

#Preview("Level control") {
    @Previewable @State var level = 1
    VStack(alignment: .leading, spacing: 10) {
        SectionHeading("They get", style: .list)
        LevelSegmentedControl(options: ["Summary", "Transcript", "Audio"], selection: $level,
                              explanations: ["The summary only. Not the transcript or the audio.",
                                             "The transcript and summary. Not the audio.",
                                             "The audio, transcript and summary."])
    }
    .padding(16)
    .screenBackground()
}
