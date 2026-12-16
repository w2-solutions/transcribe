import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Now card at the top of Recordings (redesign of 2026-12-16; board A2-Now-states; `home-timeline.md` "The Now
/// card"): what is going on now (a minimised recording, always-on listening or Keep going, setup, an import) and at most
/// one notice. `NowCard.resolve(_:)` decides what it shows; nothing shows when the card is empty.
///
/// SKELETON (workstream 0.3; tranche 2.2 owns it): a plain card naming its state. Its accessibility value is the state's
/// `accessibilityValue`, or `notice`.
struct NowCardView: View {
    let card: NowCard

    init(card: NowCard) {
        self.card = card
    }

    var body: some View {
        if !card.isEmpty {
            NowCardShell(tone: tone) {
                Text(card.main?.accessibilityValue ?? card.notice?.accessibilityValue ?? "")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.NowCard.card)
            .accessibilityValue(card.main?.accessibilityValue ?? "notice")
        }
    }

    private var tone: NowCardShell<Text>.Tone {
        switch card.main {
        case .recording?: .recording
        case .keepGoing?, .listening?: .ink
        case .alwaysOnPaused?: .grey
        case .settingUp?, .setupFailed?, .importing?, nil: .white
        }
    }
}
