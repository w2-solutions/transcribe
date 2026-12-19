import SwiftUI
import TranscribeCore

/// The boards' player (T-iPhone-Transcript, T-Mac-Transcript; tranche 3c). iPhone: a 56 pt glass capsule with a
/// 40 pt ink play/pause disc (white glyph), the waveform scrubber (bars 3 pt with 2 pt gaps, 26 tall, in the
/// speakers' colours, played bars full and the rest at 35 %; drag or tap to seek; VoiceOver adjusts ±5 s), the time
/// "0:12 / 42:10" 13 pt secondary, and the speed chip "1×" (30 tall, 13 semibold, ink at 6 %). Mac (glass build of
/// 2026-12-19, board Main): the same row in a floating 44 pt glass capsule, at most 420 wide and centred at the foot
/// of the transcript pane (it was a docked strip with a hairline above), a 32 pt disc, 24 pt bars and a 24 pt round
/// speed chip. Marker ticks (accent, 2 × 6 pt) under the bars.
/// Hard-coded ids (keep in sync with `AX.Transcript.player*` and `AX.Player`): transcript.player (the bar),
/// player.playButton, transcript.player.position (the scrubber), player.time, transcript.player.speed.
public struct PlayerBar: View {
    let isPlaying: Bool
    let currentTime: TimeInterval
    let duration: TimeInterval
    let rate: Float
    /// Bars for a given count; the count follows the scrubber's real width (one bar per 6 pt).
    let barSource: (Int) -> [WaveformBars.Bar]
    let markers: [TimeInterval]
    let onTogglePlay: () -> Void
    let onSeek: (TimeInterval) -> Void
    let onCycleRate: () -> Void

    public init(isPlaying: Bool, currentTime: TimeInterval, duration: TimeInterval, rate: Float,
                bars: [WaveformBars.Bar], markers: [TimeInterval] = [],
                onTogglePlay: @escaping () -> Void, onSeek: @escaping (TimeInterval) -> Void, onCycleRate: @escaping () -> Void) {
        self.isPlaying = isPlaying; self.currentTime = currentTime; self.duration = duration; self.rate = rate
        self.barSource = { _ in bars }; self.markers = markers
        self.onTogglePlay = onTogglePlay; self.onSeek = onSeek; self.onCycleRate = onCycleRate
    }

    /// Additive: bars built for the scrubber's measured width, so they never overflow it at large text sizes.
    public init(isPlaying: Bool, currentTime: TimeInterval, duration: TimeInterval, rate: Float,
                barsForCount: @escaping (Int) -> [WaveformBars.Bar], markers: [TimeInterval] = [],
                onTogglePlay: @escaping () -> Void, onSeek: @escaping (TimeInterval) -> Void, onCycleRate: @escaping () -> Void) {
        self.isPlaying = isPlaying; self.currentTime = currentTime; self.duration = duration; self.rate = rate
        self.barSource = barsForCount; self.markers = markers
        self.onTogglePlay = onTogglePlay; self.onSeek = onSeek; self.onCycleRate = onCycleRate
    }

    /// One bar per 5 pt of scrubber (3 pt bar + 2 pt gap, as the boards), at least 8.
    public static func barCount(forWidth width: CGFloat) -> Int { Swift.max(8, Int(width / 5)) }

    private var fraction: Double { duration > 0 ? Swift.min(1, Swift.max(0, currentTime / duration)) : 0 }

    public var body: some View {
        HStack(spacing: Metrics.spacing) {
            Button(action: onTogglePlay) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: Metrics.glyph, weight: .semibold))
                    .foregroundStyle(DS.Colour.onInk)
                    .frame(width: Metrics.disc, height: Metrics.disc)
                    .background(Circle().fill(DS.Colour.ink))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("player.playButton")

            scrubber
                .frame(minWidth: 80)
                .layoutPriority(1)

            // The bar has a fixed height, so its labels stop growing at xxLarge; at accessibility sizes the time shows
            // the current position only.
            ViewThatFits(in: .horizontal) {
                timeLabel(showsTotal: true)
                timeLabel(showsTotal: false)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityIdentifier("player.time")
            // Placed before the scrubber, so "0:12 / 42:10" shows whenever it fits (the scrubber's priority used to take
            // its room and leave "0:12" alone on every phone; G3b). The scrubber keeps its 80 pt minimum.
            .layoutPriority(2)

            Button(action: onCycleRate) {
                Text(DisplayFormat.rate(rate))
                    .font(.system(size: Metrics.speedText, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    // Never narrower than its text: the scrubber's priority squeezed "1×" to "1" (G3b).
                    .fixedSize()
                    .padding(.horizontal, Metrics.speedPadding)
                    .frame(height: Metrics.speedHeight)
                    .background { speedShape.fill(DS.Colour.ink.opacity(0.06)) }
                    .contentShape(speedShape)
                    #if os(iOS)
                    // The chip is drawn 30 tall; the tap target stays 44.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    #endif
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityLabel("Speed")
            .accessibilityValue(DisplayFormat.rate(rate))
            .accessibilityIdentifier("transcript.player.speed")
        }
        #if os(macOS)
        // The glass build's floating capsule (board Main): 44 pt high, at most 420 wide, centred over the foot of
        // the transcript pane. It was a docked strip on the ground with a hairline above.
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: Metrics.macCapsuleHeight)
        .frame(maxWidth: Metrics.macCapsuleMaxWidth)
        .glassEffect(.regular, in: .capsule)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 16)
        #else
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(height: DS.Size.playerHeight)
        .glassEffect(.regular, in: .capsule)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("transcript.player")
    }

    private var speedShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.speedRadius, style: .continuous)
    }

    private func timeLabel(showsTotal: Bool) -> some View {
        Text(showsTotal ? DisplayFormat.duration(currentTime) + " / " + DisplayFormat.duration(duration)
                        : DisplayFormat.duration(currentTime))
            .font(DS.Typo.meta.monospacedDigit())
            .foregroundStyle(DS.Colour.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    private var scrubber: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                WaveformBars(bars: barSource(Self.barCount(forWidth: w)), barWidth: 3, spacing: 2,
                             maxHeight: Metrics.bars, playedFraction: fraction)
                    .frame(width: w, height: Metrics.bars)
                    .clipped()
                    .position(x: w / 2, y: geo.size.height / 2)
                ForEach(Array(markers.enumerated()), id: \.offset) { _, t in
                    if duration > 0 {
                        RoundedRectangle(cornerRadius: 1).fill(DS.Colour.accent)
                            .frame(width: 2, height: 6)
                            .position(x: w * CGFloat(t / duration), y: geo.size.height - 3)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard w > 0, duration > 0 else { return }
                onSeek(Swift.max(0, Swift.min(1, value.location.x / w)) * duration)
            })
        }
        .frame(height: Metrics.scrubberHeight)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(DisplayFormat.duration(currentTime)) of \(DisplayFormat.duration(duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek(Swift.min(duration, currentTime + 5))
            case .decrement: onSeek(Swift.max(0, currentTime - 5))
            @unknown default: break
            }
        }
        #if os(macOS)
        // macOS drops the value of an element with no role, so "0:12 of 0:20" never reached VoiceOver or the tests
        // (G4); the static-text role carries it.
        .accessibilityAddTraits(.isStaticText)
        #endif
        .accessibilityIdentifier("transcript.player.position")
    }

    /// The boards' sizes per platform.
    private enum Metrics {
        #if os(macOS)
        static let spacing: CGFloat = 12, disc: CGFloat = 32, glyph: CGFloat = 12, bars: CGFloat = 24
        static let scrubberHeight: CGFloat = 32
        static let speedHeight: CGFloat = 24, speedRadius: CGFloat = 12, speedPadding: CGFloat = 8, speedText: CGFloat = 13
        static let macCapsuleHeight: CGFloat = 44, macCapsuleMaxWidth: CGFloat = 420
        #else
        static let spacing: CGFloat = 10, disc: CGFloat = 40, glyph: CGFloat = 14, bars: CGFloat = 26
        static let scrubberHeight: CGFloat = 44
        static let speedHeight: CGFloat = 30, speedRadius: CGFloat = 15, speedPadding: CGFloat = 9, speedText: CGFloat = 13
        #endif
    }
}

#Preview("Player bar") {
    let bars = previewPeaks.enumerated().map { i, p in
        WaveformBars.Bar(height: p, color: SpeakerPalette.colour(slot: i < 11 ? 0 : 1).dot)
    }
    VStack { Spacer() }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaBar(edge: .bottom) {
            PlayerBar(isPlaying: false, currentTime: 12, duration: 20, rate: 1, bars: bars, markers: [14],
                      onTogglePlay: {}, onSeek: { _ in }, onCycleRate: {})
                .padding(.horizontal, 12)
        }
        .screenBackground()
}
