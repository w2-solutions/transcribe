import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Speech models setup (redesign §2.1.5, §2.1.7, §3.4):
/// - while the models get ready after an install or update, the setup progress (`SetupStatusView`), revealed only
///   when setup takes longer than a moment (`ModelManager.setupCard`), then "Ready" briefly;
/// - when the bundled models fail to load or are missing from this copy of the app, the failure and "Try again".
/// Recording works meanwhile; recordings wait for the models before processing.
///
/// The whole card (every `library.setup.*` id), shown by the home (iPhone `HomeView`, Mac `MacTimelineColumn`) while
/// the library is empty: with recordings the Now card shows setup instead (`NowCard.resolve`). Until the swap
/// (2026-12-16) the old Library also showed it in a setup sheet, and the Mac's old list as a compact row.
struct ModelsCard: View {
    /// Recordings waiting for setup (from the list's own query).
    var waitingCount = 0
    /// On a card surface (in a list), or bare (inside a sheet or popover, which is its own surface).
    var framed = true

    @Environment(AppEnvironment.self) private var env

    private var models: ModelManager { env.models }

    init(waitingCount: Int = 0, framed: Bool = true) {
        self.waitingCount = waitingCount; self.framed = framed
    }

    /// The card shows while setup runs (once revealed) or after a failure.
    static func isShown(_ models: ModelManager) -> Bool {
        if case .failed = models.status { return true }
        return models.setupCard != .hidden
    }

    /// Recordings stored as waiting for the speech models.
    static func waitingCount(_ recordings: [Recording]) -> Int {
        recordings.filter { $0.stage.isProcessing && $0.queueReason == .modelsNotReady }.count
    }

    @ViewBuilder var body: some View {
        let content = Group {
            if case .failed = models.status {
                failure
            } else {
                // On a list (framed) the brief card; the sheet and popover (bare) say everything.
                SetupStatusView(style: .card, prefix: AX.Setup.library, waitingCount: waitingCount, brief: framed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if framed {
            content
                .cardSurface()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AX.Library.modelsCard)
        } else {
            content
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AX.Library.modelsCard)
        }
    }

    private var failure: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Speech models couldn't load")
                .font(DS.Typo.headline)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            Text(models.failureText ?? ModelManager.Copy.loadFailed)
                .font(DS.Typo.subheadline)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GlassCapsuleButton("Try again", systemImage: "arrow.clockwise", height: 44) { retry() }
                .padding(.top, 4)
                .accessibilityIdentifier(AX.Library.modelsRetryButton)
        }
    }

    private func retry() {
        let models = self.models
        Task { await models.retry() }
    }
}
