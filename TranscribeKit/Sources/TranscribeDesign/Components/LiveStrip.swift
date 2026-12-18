import SwiftUI

/// A recording in progress while its screen is hidden: a red capsule whose six white bars are the live meter (the
/// record key's own bars), the elapsed time, and a way back. On the iPhone Library it takes the record key's place
/// in the dock (no stop target: stopping happens on the recording screen); on the Mac toolbar it replaces the record
/// control and carries a stop button.
public struct LiveStrip: View {
    public enum Size: Sendable { case dock /*196 × 56*/, toolbar /*~150 × 30*/ }

    let size: Size
    let isPaused: Bool
    let elapsed: String
    let spokenElapsed: String
    let levels: (any RecordKeyLevelSource)?
    let onShow: () -> Void
    let onStop: (() -> Void)?
    let stopAccessibilityID: String?

    private let a11y = DesignAccessibility()

    /// - Parameters:
    ///   - elapsed: the visible time, "0:14".
    ///   - spokenElapsed: the same for VoiceOver, "0 minutes 14 seconds".
    ///   - onShow: the strip body: show the recording again.
    ///   - onStop: the toolbar strip's stop button (ignored on the dock strip).
    ///   - stopAccessibilityID: the stop button's id (`mac.toolbar.stop`). The caller's `.accessibilityIdentifier` on
    ///     the strip names the strip body.
    public init(size: Size, isPaused: Bool, elapsed: String, spokenElapsed: String,
                levels: (any RecordKeyLevelSource)?, onShow: @escaping () -> Void, onStop: (() -> Void)?,
                stopAccessibilityID: String? = nil) {
        self.size = size; self.isPaused = isPaused; self.elapsed = elapsed; self.spokenElapsed = spokenElapsed
        self.levels = levels; self.onShow = onShow; self.onStop = onStop; self.stopAccessibilityID = stopAccessibilityID
    }

    private var label: String {
        isPaused ? "Recording paused, \(spokenElapsed). Show recording." : "Recording, \(spokenElapsed). Show recording."
    }

    private var fill: Color { isPaused ? DS.Colour.ink : DS.Colour.recordStrong }
    /// White on red; on the paused ink fill, the colour that reads on ink in either mode.
    private var foreground: Color { isPaused ? DS.Colour.onInk : .white }
    private var mode: RecordKey.Mode { isPaused ? .paused : .recording }

    public var body: some View {
        switch size {
        case .dock: dock
        case .toolbar: toolbar
        }
    }

    // MARK: iPhone dock

    /// The Mac's sits in the home's sidebar beside its stop button, so it is narrower there.
    #if os(macOS)
    private static let dockMinWidth: CGFloat = 150
    #else
    private static let dockMinWidth: CGFloat = 196
    #endif

    private var dock: some View {
        Button(action: onShow) {
            HStack(spacing: 6) {
                RecordKeyBars(mode: mode, isPressed: false, metrics: RecordKeyGeometry.dockStripBars, levels: levels,
                              accessibilityID: nil)
                time
                Spacer(minLength: 4)
                Image(systemName: "chevron.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(foreground.opacity(0.7))
            }
            .padding(.leading, 8)
            .padding(.trailing, 20)
            // 196 wide; a long "Paused 1:02:05" widens it rather than clipping the time.
            .frame(minWidth: Self.dockMinWidth, minHeight: 56, maxHeight: 56)
            .fixedSize(horizontal: true, vertical: false)
            .background { Capsule(style: .continuous).fill(fill) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(a11y.reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3), value: isPaused)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Mac toolbar

    private var toolbar: some View {
        HStack(spacing: 4) {
            Button(action: onShow) {
                HStack(spacing: 6) {
                    RecordKeyBars(mode: mode, isPressed: false, metrics: RecordKeyGeometry.toolbarStripBars,
                                  levels: levels, accessibilityID: nil, liveInterval: 1.0 / 15)
                    time
                    Spacer(minLength: 0)
                }
                .padding(.leading, 6)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)

            if let onStop {
                Button(action: onStop) {
                    Circle().fill(foreground)
                        .frame(width: 22, height: 22)
                        .overlay {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(DS.Colour.record)
                                .frame(width: 9, height: 9)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Stop Recording")
                .accessibilityLabel("Stop recording")
                .modifier(OptionalIdentifier(id: stopAccessibilityID))
            }
        }
        .padding(.trailing, 4)
        // About 150 wide whatever the toolbar offers; a long time widens it.
        .frame(minWidth: 150, minHeight: 30, maxHeight: 30)
        .fixedSize(horizontal: true, vertical: false)
        .background { Capsule(style: .continuous).fill(fill) }
        .glassEffect(.clear.interactive(), in: .capsule)
        .animation(a11y.reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3), value: isPaused)
        // The caller's id lands on the strip body's button (the element with the "Show recording" label); the stop
        // button keeps its own `stopAccessibilityID`.
    }

    private var time: some View {
        Text(isPaused ? "Paused \(elapsed)" : elapsed)
            .font(DS.Typo.monoStatus)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize()
            .contentTransition(.numericText())
    }
}

private struct OptionalIdentifier: ViewModifier {
    let id: String?
    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

@MainActor private final class StripPreviewLevels: RecordKeyLevelSource {
    var recordKeyLevels: [Float] = [0.30, 0.62, 0.84, 0.46, 0.27, 0.55]
}

#Preview("Live strip") {
    let levels = StripPreviewLevels()
    VStack(spacing: 20) {
        LiveStrip(size: .dock, isPaused: false, elapsed: "0:14", spokenElapsed: "0 minutes 14 seconds",
                  levels: levels, onShow: {}, onStop: nil)
        LiveStrip(size: .dock, isPaused: true, elapsed: "0:14", spokenElapsed: "0 minutes 14 seconds",
                  levels: levels, onShow: {}, onStop: nil)
        LiveStrip(size: .toolbar, isPaused: false, elapsed: "12:48", spokenElapsed: "12 minutes 48 seconds",
                  levels: levels, onShow: {}, onStop: {})
        LiveStrip(size: .toolbar, isPaused: true, elapsed: "12:48", spokenElapsed: "12 minutes 48 seconds",
                  levels: levels, onShow: {}, onStop: {})
    }
    .padding(30)
    .screenBackground()
}
