import SwiftUI

/// One line of status in floating glass (the iPhone Library's status slot: "Getting ready · 60%", "Importing audio…",
/// "iCloud sync paused"; and the look of the always-on pill). Ink text, never secondary inside glass. With an action
/// it is a button whose label is its whole sentence.
public struct StatusCapsule: View {
    public enum Leading: Sendable {
        /// An SF Symbol in a colour ("exclamationmark.triangle" in destructive).
        case symbol(String, Color)
        /// A 12 pt accent progress ring; nil while the fraction is unknown (a turning arc).
        case progress(Double?)
        /// An indeterminate spinner.
        case spinner
    }

    let leading: Leading
    let title: String
    let action: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(leading: Leading, title: String, action: (() -> Void)?) {
        self.leading = leading; self.title = title; self.action = action
    }

    public var body: some View {
        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isButton)
        } else {
            content
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
        }
    }

    private var content: some View {
        HStack(spacing: 6) {
            StatusIndicator(leading: leading)
            Text(title)
                .scaledFont(size: 14, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(DS.Colour.ink)
                // One line; two at accessibility sizes, then truncation.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 32)
        // A 44 pt touch area around the 32 pt capsule on the iPhone, without moving the layout.
        .contentShape(Capsule().inset(by: -Self.hitOutset))
    }

    /// How far the touch area reaches past the 32 pt capsule (the always-on pill uses it too).
    public static var hitOutset: CGFloat {
        #if os(iOS)
        (DS.Space.hit - 32) / 2
        #else
        0
        #endif
    }
}

/// The 12 pt leading indicator.
private struct StatusIndicator: View {
    let leading: StatusCapsule.Leading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        Group {
            switch leading {
            case .symbol(let name, let colour):
                Image(systemName: name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colour)
            case .progress(let fraction?):
                ring(trim: Swift.max(0.04, Swift.min(1, fraction)))
            case .progress(nil):
                ring(trim: 0.28)
                    .rotationEffect(.degrees(turning ? 360 : 0))
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { turning = true }
                    }
            case .spinner:
                ProgressView()
                    .controlSize(.mini)
                    .tint(DS.Colour.secondary)
            }
        }
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
    }

    private func ring(trim: Double) -> some View {
        ZStack {
            Circle().stroke(DS.Colour.accent.opacity(0.18), lineWidth: 2)
            Circle().trim(from: 0, to: trim)
                .stroke(DS.Colour.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(1)
    }
}

#Preview("Status capsules") {
    VStack(spacing: 12) {
        StatusCapsule(leading: .progress(0.6), title: "Getting ready · 60%") {}
        StatusCapsule(leading: .progress(nil), title: "Getting ready") {}
        StatusCapsule(leading: .symbol("exclamationmark.triangle", DS.Colour.destructive),
                      title: "Speech models couldn't load") {}
        StatusCapsule(leading: .spinner, title: "Importing audio…", action: nil)
        StatusCapsule(leading: .symbol("exclamationmark.icloud", DS.Colour.warningText), title: "iCloud sync paused") {}
    }
    .padding(30)
    .screenBackground()
}
