import SwiftUI

/// One thing Transcribe can do, with its state and its one action (the glass build of 2026-12-19; board
/// S-Mac-Overview "What Transcribe can do": "Record a conversation · ● Ready · Microphone and Mac audio · fn Z ·
/// [Record]"). A PLAIN row for a `ListCard` (which pads it and draws the dividers); not glass, not a button.
///
/// Mac: a 28 pt tinted tile, the title (13 pt semibold, with `detail` under it in 12 pt secondary) in a 200 pt
/// column, then the state as a `StatusDotLabel`, the key cap and the action at the right; 40 pt high. iPhone: a 30 pt
/// tile, the title (16 pt medium) with the detail and the state under it, the key cap left out, the action at the
/// right; 52 pt or taller.
///
/// VoiceOver: the tile, title, detail and state are ONE element (label the title, value the state, hint the detail)
/// carrying `id`, so a UI test reads the state from the row's value; the action is its own element beside it, with
/// whatever id the caller gave it. The row itself is not a container and has no id.
public struct CapabilityRow<Action: View>: View {
    let systemImage: String
    let tint: Color
    let title: String
    let detail: String?
    let state: String
    let tone: StatusTone
    let keyCap: String?
    let id: String?
    let action: Action

    public init(systemImage: String, tint: Color, title: String, detail: String? = nil,
                state: String, tone: StatusTone, keyCap: String? = nil, id: String? = nil,
                @ViewBuilder action: () -> Action) {
        self.systemImage = systemImage; self.tint = tint; self.title = title; self.detail = detail
        self.state = state; self.tone = tone; self.keyCap = keyCap; self.id = id; self.action = action()
    }

    public var body: some View {
        HStack(spacing: Self.spacing) {
            info
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(state)
                .modifier(OptionalAccessibilityHint(hint: detail))
                // macOS drops the value of an element with no role.
                .accessibilityAddTraits(.isStaticText)
                .modifier(OptionalAccessibilityID(id: id))
            action
        }
        .padding(.vertical, Self.vertical)
        .frame(minHeight: Self.minHeight)
    }

    private var tile: some View {
        RoundedRectangle(cornerRadius: Self.tileRadius, style: .continuous)
            .fill(tint.opacity(0.12))
            .frame(width: Self.tileSize, height: Self.tileSize)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: Self.glyphSize, weight: .medium))
                    .foregroundStyle(tint)
            }
            .accessibilityHidden(true)
    }

    #if os(macOS)
    private static var spacing: CGFloat { 12 }
    private static var vertical: CGFloat { 6 }
    private static var minHeight: CGFloat { 44 }
    private static var tileSize: CGFloat { 28 }
    private static var tileRadius: CGFloat { 7 }
    private static var glyphSize: CGFloat { 14 }
    private static var titleColumn: CGFloat { 200 }

    private var info: some View {
        HStack(spacing: Self.spacing) {
            tile
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // With a sentence under the title the words take the room; else the states line up in a column.
            .frame(minWidth: detail == nil ? Self.titleColumn : nil,
                   maxWidth: detail == nil ? Self.titleColumn : .infinity, alignment: .leading)
            StatusDotLabel(state, tone: tone)
                // One line beside a sentence: the sentence gives way, not the state.
                .fixedSize(horizontal: detail != nil, vertical: false)
                .frame(maxWidth: detail == nil ? .infinity : nil, alignment: .leading)
            if let keyCap {
                KeyCap(keyCap)
            }
        }
    }
    #else
    private static var spacing: CGFloat { 12 }
    private static var vertical: CGFloat { 8 }
    private static var minHeight: CGFloat { DS.Size.settingsRow }
    private static var tileSize: CGFloat { DS.Size.iconTile }
    private static var tileRadius: CGFloat { DS.Radius.iconTile }
    private static var glyphSize: CGFloat { 16 }

    private var info: some View {
        HStack(spacing: Self.spacing) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(size: 16, weight: .medium, relativeTo: .callout)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                StatusDotLabel(state, tone: tone)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    #endif
}

public extension CapabilityRow where Action == EmptyView {
    /// A row with no action at its right.
    init(systemImage: String, tint: Color, title: String, detail: String? = nil,
         state: String, tone: StatusTone, keyCap: String? = nil, id: String? = nil) {
        self.init(systemImage: systemImage, tint: tint, title: title, detail: detail, state: state, tone: tone,
                  keyCap: keyCap, id: id, action: { EmptyView() })
    }
}

private struct OptionalAccessibilityHint: ViewModifier {
    let hint: String?
    func body(content: Content) -> some View {
        if let hint { content.accessibilityHint(hint) } else { content }
    }
}

#Preview("Capability rows") {
    VStack(alignment: .leading, spacing: 8) {
        InspectorSectionHeading("What Transcribe can do")
        ListCard {
            CapabilityRow(systemImage: "mic", tint: DS.Colour.accent, title: "Record a conversation",
                          state: "Ready · Microphone and Mac audio", tone: .on, keyCap: "fn Z") {
                Button("Record") {}.buttonStyle(PillButtonStyle())
            }
            CapabilityRow(systemImage: "text.cursor", tint: DS.Colour.accent, title: "Dictate anywhere",
                          state: "Pasting needs a one-time permission", tone: .problem, keyCap: "fn X") {
                Button("Turn On Pasting…") {}.buttonStyle(PillButtonStyle(.primary))
            }
            CapabilityRow(systemImage: "clock.arrow.circlepath", tint: DS.Colour.accent, title: "Keep the last hour",
                          detail: "Always-on", state: "Off", tone: .off) {
                Button("Turn On…") {}.buttonStyle(PillButtonStyle())
            }
            CapabilityRow(systemImage: "icloud", tint: DS.Colour.accent, title: "Sync and share",
                          state: "iCloud on · sharing with Sam", tone: .on)
        }
    }
    .padding(16)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .glassWash()
}
