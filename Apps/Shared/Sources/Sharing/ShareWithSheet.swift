import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What a share sheet is for: a recording or a tag, and its name as the title shows it ("Weekly sync", "💼 Work").
struct ShareRequest: Identifiable, Equatable {
    let target: ShareTarget
    let title: String
    var id: UUID { target.id }
}

extension View {
    /// The share sheet for `request` (`sharing-ui.md` "Share sheet"; with the redesign's home, `contact-sharing.md`
    /// "The share sheet"): an iPhone sheet with detents, a Mac sheet. `onOpenICloud` replaces the sheet's own Open
    /// iCloud Settings route when the presenter is itself a sheet (the tag picker): it closes itself first, so the
    /// iCloud page is not pushed under it. The new sheet's toast ("Shared with Sam", "Sharing updated") shows here, over
    /// the presenter, once the sheet has closed.
    func shareWithSheet(_ request: Binding<ShareRequest?>, onOpenICloud: (() -> Void)? = nil) -> some View {
        modifier(ShareSheetPresenter(request: request, onOpenICloud: onOpenICloud))
    }
}

/// Presents `ShareWithSheet` and shows its toast over the presenter after it closes.
private struct ShareSheetPresenter: ViewModifier {
    @Binding var request: ShareRequest?
    let onOpenICloud: (() -> Void)?
    @State private var toast: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $request) { r in
                ShareWithSheet(request: r, onOpenICloud: onOpenICloud, onShared: { text in show(text) })
            }
            .toast(toast, systemImage: "checkmark", id: AX.Share.toast)
    }

    /// The same words twice in a row still show (the toast shows on a change of its text).
    private func show(_ text: String) {
        toast = nil
        Task { @MainActor in
            await Task.yield()
            toast = text
        }
    }
}

/// The share sheet: the redesign's (`ShareSheetView`: one "They get" level, people to tick, one Share button;
/// `contact-sharing.md`; both apps, decision 6). The old sheet with a level menu per person (`LegacyShareWithSheet`)
/// went at the swap (2026-12-16, tranche 3.1).
struct ShareWithSheet: View {
    let request: ShareRequest
    /// Open iCloud Settings when the presenter routes it (a sheet itself); nil: this sheet closes and pushes the page.
    var onOpenICloud: (() -> Void)? = nil
    /// The new sheet shared or changed something and closed: the toast's words ("Shared with Sam", "Sharing updated").
    var onShared: ((String) -> Void)? = nil

    var body: some View {
        ShareSheetView(request: request, onOpenICloud: onOpenICloud, onShared: onShared)
    }
}
