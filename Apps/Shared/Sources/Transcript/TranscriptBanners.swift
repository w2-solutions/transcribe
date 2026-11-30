import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// "Is this Karan?" (redesign §4.8): one quiet line inside the header, no card.
///
/// `▶  Speaker 2 sounds like Karan.          Yes   No   ×`
///
/// Yes confirms, No stores the negative and opens naming, × ("Not now") hides the line for this recording on this
/// device (`AskDismissals`); the "Karan?" chip in the speakers line still opens the question in the naming sheet. At
/// accessibility text sizes the buttons wrap to a second line.
struct AskRow: View {
    let speaker: TranscriptSpeaker
    /// The other-device copy (`DeviceCopy.askFromOtherDevice`) when the voice was learned elsewhere; nil gives
    /// "Speaker 2 sounds like Karan."
    var detail: String? = nil
    /// False without local audio: no play disc.
    var canPlay: Bool = true
    let isPlaying: Bool
    let onPlay: () -> Void
    let onYes: () -> Void
    let onNo: () -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var name: String { speaker.suggestedName ?? speaker.name }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        playDisc
                        sentence
                    }
                    HStack(spacing: 4) {
                        buttons
                        Spacer(minLength: 0)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    playDisc
                    sentence
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)
                    HStack(spacing: 0) { buttons }
                        .fixedSize()
                        .padding(.trailing, -12)   // the × keeps its 44 pt hit area; its glyph lines up with the times
                }
            }
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Is this \(name)?")
        .accessibilityIdentifier(AX.Transcript.askBanner)
    }

    @ViewBuilder private var playDisc: some View {
        if canPlay {
            let palette = SpeakerPalette.colour(slot: speaker.slot)
            Button(action: onPlay) {
                Circle()
                    .fill(palette.fill)
                    .frame(width: 28, height: 28)
                    .overlay {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.text)
                    }
                    .frame(width: DS.Space.hit, height: DS.Space.hit)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -8)   // the 44 pt hit area overlaps the margin; the disc lines up with the text
            .accessibilityLabel(isPlaying ? "Pause clip" : "Play a clip of \(speaker.name)")
            .accessibilityIdentifier(AX.Transcript.askPlay)
        }
    }

    private var sentence: some View {
        Text(detail ?? "\(speaker.name) sounds like \(name).")
            .font(DS.Typo.subheadline)
            .foregroundStyle(DS.Colour.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(AX.Transcript.askDetail)
    }

    @ViewBuilder private var buttons: some View {
        textButton("Yes", weight: .semibold, colour: DS.Colour.ink, action: onYes)
            .accessibilityLabel("Yes, this is \(name)")
            .accessibilityIdentifier(AX.Transcript.askYes)
        textButton("No", weight: .regular, colour: DS.Colour.secondary, action: onNo)
            .accessibilityLabel("No, not \(name)")
            .accessibilityIdentifier(AX.Transcript.askNo)
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DS.Colour.tertiary)
                .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Not now")
        .accessibilityLabel("Not now")
        .accessibilityIdentifier(AX.Transcript.askDismiss)
    }

    private func textButton(_ title: String, weight: Font.Weight, colour: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typo.subheadline.weight(weight))
                .foregroundStyle(colour)
                .padding(.horizontal, 7)
                .frame(minHeight: DS.Space.hit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "No speech found in this recording." The audio can still be played, when it is on this device.
struct NoSpeechCard: View {
    /// False when the audio is not on this device: the card then does not offer playing it.
    var canPlay: Bool = true

    var body: some View {
        HStack(spacing: 12) {
            BannerIcon(systemImage: "waveform.slash", tint: DS.Colour.secondary, fill: DS.Colour.neutralFill)
            VStack(alignment: .leading, spacing: 2) {
                Text("No speech found in this recording.")
                    .font(.headline)
                    .foregroundStyle(DS.Colour.ink)
                if canPlay {
                    Text("You can still play the audio.")
                        .scaledFont(size: 14, relativeTo: .subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cardSurface(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16), radius: DS.Radius.banner)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Transcript.noSpeechCard)
    }
}

/// "Couldn't finish processing" with Try again (§6.4).
struct FailedCard: View {
    let message: String?
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                BannerIcon(systemImage: "exclamationmark.triangle", tint: DS.Colour.destructive,
                           fill: DS.Colour.destructive.opacity(0.10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(TranscriptViewState.failedTitle)
                        .font(.headline)
                        .foregroundStyle(DS.Colour.ink)
                    Text(message ?? "Something went wrong while working out who said what.")
                        .scaledFont(size: 14, relativeTo: .subheadline)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GlassCapsuleButton("Try again", systemImage: "arrow.clockwise", height: 44, action: onRetry)
                .accessibilityIdentifier(AX.Transcript.retryButton)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16), radius: DS.Radius.banner)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TranscriptViewState.failedTitle)
        .accessibilityIdentifier(AX.Transcript.failedCard)
    }
}

/// 40 pt tinted circle with a symbol.
struct BannerIcon: View {
    let systemImage: String
    let tint: Color
    let fill: Color

    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: 40, height: 40)
            .overlay { Image(systemName: systemImage).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint) }
            .accessibilityHidden(true)
    }
}
