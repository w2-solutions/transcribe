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
/// Styles:
/// - `.full`: the whole card (every `library.setup.*` id). The iPhone's empty Library and the setup sheet the status
///   capsule opens; the Mac's empty list and the compact row's popover.
/// - `.compactRow` (Mac list with recordings): one 36 pt line, "Getting ready on this Mac · 60%" over a 2 pt accent
///   hairline, or "Speech models couldn't load" with Try Again; a click shows the full card in a popover.
struct ModelsCard: View {
    enum Style { case full, compactRow }

    var style: Style = .full
    /// Recordings waiting for setup (from the list's own query).
    var waitingCount = 0
    /// `.full` only: on a card surface (in a list), or bare (inside a sheet or popover, which is its own surface).
    var framed = true

    @Environment(AppEnvironment.self) private var env

    private var models: ModelManager { env.models }

    init(style: Style = .full, waitingCount: Int = 0, framed: Bool = true) {
        self.style = style; self.waitingCount = waitingCount; self.framed = framed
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

    var body: some View {
        switch style {
        case .full: full
        case .compactRow: ModelsCompactRow(waitingCount: waitingCount)
        }
    }

    @ViewBuilder private var full: some View {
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

/// The Mac list's one-line setup row (`ModelsCard(style: .compactRow)`).
private struct ModelsCompactRow: View {
    let waitingCount: Int
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingCard = false

    var body: some View {
        let models = env.models
        Group {
            if case .failed = models.status {
                failure
            } else {
                TimelineView(.periodic(from: .now, by: reduceMotion || env.config.uiTesting ? 1 : 0.5)) { _ in
                    let snapshot = models.setupSnapshot(at: models.uptime())
                    progress(snapshot.fraction)
                }
            }
        }
        .popover(isPresented: $isShowingCard, arrowEdge: .bottom) {
            ModelsCard(style: .full, waitingCount: waitingCount, framed: false)
                .padding(16)
                .frame(width: 320)
        }
        .accessibilityIdentifier(AX.Library.modelsCard)
    }

    private func progress(_ fraction: Double) -> some View {
        let percent = fraction > 0 ? Int((fraction * 100).rounded()) : nil
        let title = Self.gettingReady(percent: percent)
        return Button { isShowingCard = true } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(title)
                        .font(DS.Typo.listMeta.weight(.medium))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 34)
                GeometryReader { geo in
                    Capsule()
                        .fill(DS.Colour.accent)
                        .frame(width: geo.size.width * Swift.min(1, Swift.max(0, fraction)), height: 2)
                }
                .frame(height: 2)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint("Shows the speech model setup")
    }

    private var failure: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.Colour.destructive)
                .accessibilityHidden(true)
            Button { isShowingCard = true } label: {
                Text("Speech models couldn't load")
                    .font(DS.Typo.listMeta.weight(.medium))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Button("Try Again") {
                let models = env.models
                Task { await models.retry() }
            }
            .controlSize(.small)
            .accessibilityIdentifier(AX.Library.modelsRetryButton)
        }
        .frame(minHeight: 36)
    }

    /// "Getting ready on this Mac · 60%" ("Getting ready on this iPhone" on a phone), no percentage while unknown.
    static func gettingReady(percent: Int?) -> String {
        let base = "\(LibraryStatus.settingUpTitle) on this \(DevicePlatform.current == .mac ? "Mac" : "iPhone")"
        return percent.map { "\(base) · \($0)%" } ?? base
    }
}

/// 6 pt accent progress bar on an ink 8% track (models card, processing panel).
struct AccentProgressBar: View {
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(DS.Colour.ink.opacity(0.08))
            .frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule()
                        .fill(DS.Colour.accent)
                        .frame(width: Swift.max(6, geo.size.width * Swift.min(1, Swift.max(0, fraction))))
                        .animation(.snappy, value: fraction)
                }
            }
            .clipShape(Capsule())
    }
}
