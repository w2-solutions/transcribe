import SwiftUI

/// The redesign's segmented control (redesign of 2026-12-16): a grey track with the chosen segment on a raised white
/// thumb. Boards: A2-Mac (the Mac header's Recordings | People), SH-iPhone-ShareSheet ("They get", through
/// `LevelSegmentedControl`). (The timeline's Group by, the boards' `.compact` use, was removed on 2026-12-17.)
///
/// | Size | iPhone | Mac |
/// |---|---|---|
/// | `.compact` | segments 28 high, 13 pt, 10 in, track radius 10 | 22 high, 12 pt, track radius 8 |
/// | `.regular` (They get, Sections) | segments 32 high in a 36 track, 14 pt, 14 in | 30 high, 13 pt |
///
/// The chosen segment is ink and semibold on `segmentThumb` with a soft shadow; the others secondary (medium in
/// `.regular`). `fillsWidth` gives every segment an equal share of the width (They get). On the iPhone each segment's
/// touch area reaches 44 pt high. The track is one VoiceOver container labelled `label`, its value the chosen
/// option's `valueText`; each segment is a button with the Selected trait.
public struct CompactSegmentedControl<Value: Hashable>: View {
    public typealias Size = CompactSegmentedControlSize

    let label: String
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    let size: Size
    let fillsWidth: Bool
    let id: String?
    let optionID: ((Value) -> String)?
    let valueText: ((Value) -> String)?

    @Namespace private var thumbSpace
    private let a11y = DesignAccessibility()
    @Environment(\.isEnabled) private var isEnabled

    /// - Parameters:
    ///   - label: what VoiceOver calls the control ("Sections", "What they get").
    ///   - options: the segments, in order.
    ///   - title: each segment's title (`\.title`).
    ///   - id: the control's accessibility id (`AX.MacHome.sections`).
    ///   - optionID: each segment's id (`AX.MacHome.recordings`, `AX.MacHome.people`).
    ///   - valueText: the control's accessibility value for the chosen option (default its title), e.g. a raw value.
    public init(_ label: String, options: [Value], selection: Binding<Value>, title: @escaping (Value) -> String,
                size: Size = .compact, fillsWidth: Bool = false, id: String? = nil,
                optionID: ((Value) -> String)? = nil, valueText: ((Value) -> String)? = nil) {
        self.label = label; self.options = options; self._selection = selection; self.title = title
        self.size = size; self.fillsWidth = fillsWidth; self.id = id; self.optionID = optionID
        self.valueText = valueText
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                segment(option)
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: size.trackRadius, style: .continuous).fill(DS.Colour.neutralFill)
        }
        .fixedSize(horizontal: !fillsWidth, vertical: false)
        .opacity(isEnabled ? 1 : 0.5)
        .animation(a11y.reduceMotion ? nil : .snappy(duration: 0.25), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(valueText?(selection) ?? title(selection))
        .modifier(OptionalAccessibilityID(id: id))
    }

    private func segment(_ option: Value) -> some View {
        let isSelected = option == selection
        let thumb = RoundedRectangle(cornerRadius: size.thumbRadius, style: .continuous)
        return Button {
            selection = option
        } label: {
            Text(title(option))
                .modifier(SegmentFont(size: size, selected: isSelected))
                .foregroundStyle(isSelected ? DS.Colour.ink : DS.Colour.secondary)
                .lineLimit(1)
                // Sharing a width, no title is cut or drawn smaller than the others: each has its words' room first
                // (`fillsWidth` then divides what is left).
                .fixedSize(horizontal: fillsWidth, vertical: false)
                .padding(.horizontal, fillsWidth ? 6 : size.padding)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(minHeight: size.height)
                .background {
                    if isSelected {
                        thumb.fill(DS.Colour.segmentThumb)
                            .shadow(color: DS.Colour.shadow.opacity(0.14), radius: 2, x: 0, y: 1)
                            .matchedGeometryEffect(id: "thumb", in: thumbSpace)
                    }
                }
                .contentShape(Rectangle().inset(by: -size.hitOutset))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title(option))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(OptionalAccessibilityID(id: optionID?(option)))
    }
}

/// `CompactSegmentedControl.Size`.
public enum CompactSegmentedControlSize: Sendable, Equatable {
    /// A small control beside a heading (28 high on the iPhone, 22 on the Mac).
    case compact
    /// They get and the Mac's Sections (32 high on the iPhone, 30 on the Mac).
    case regular

    #if os(macOS)
    var height: CGFloat { self == .compact ? 22 : 30 }
    var fontSize: CGFloat { self == .compact ? 12 : 13 }
    var padding: CGFloat { self == .compact ? 10 : 14 }
    var trackRadius: CGFloat { self == .compact ? 8 : 10 }
    var thumbRadius: CGFloat { self == .compact ? 6 : 8 }
    var hitOutset: CGFloat { 0 }
    #else
    var height: CGFloat { self == .compact ? 28 : 32 }
    var fontSize: CGFloat { self == .compact ? 13 : 14 }
    var padding: CGFloat { self == .compact ? 10 : 14 }
    var trackRadius: CGFloat { 10 }
    var thumbRadius: CGFloat { 8 }
    /// How far a segment's touch area reaches above and below it, to 44 pt.
    var hitOutset: CGFloat { (DS.Space.hit - height - 4) / 2 }
    #endif
}

private struct SegmentFont: ViewModifier {
    let size: CompactSegmentedControlSize
    let selected: Bool

    private var weight: Font.Weight {
        if selected { return .semibold }
        return size == .regular ? .medium : .regular
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: size.fontSize, weight: weight))
        #else
        content.scaledFont(size: size.fontSize, weight: weight,
                           relativeTo: size == .compact ? .footnote : .subheadline)
        #endif
    }
}

#Preview("Segmented controls") {
    @Previewable @State var pane = "Recordings"
    @Previewable @State var level = 1
    VStack(alignment: .leading, spacing: 20) {
        HStack {
            Text("Today").font(.title3.bold())
            Spacer()
            CompactSegmentedControl("Sections", options: ["Recordings", "People"], selection: $pane,
                                    title: { $0 })
        }
        CompactSegmentedControl("What they get", options: [0, 1, 2], selection: $level,
                                title: { ["Summary", "Transcript", "Audio"][$0] }, size: .regular, fillsWidth: true)
    }
    .padding(16)
    .screenBackground()
}
