import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The toast after an always-on save (`AlwaysOnController.lastToast`): "Saved the last 15 min" with Open, "Saved 1 h
/// 14 min" with Open and Delete (Keep going ended), "Keep going saved 3 h. Still keeping.", "Nothing to save yet" or
/// "Not enough space to save…". Its words and buttons are `AlwaysOnToast.copy(platform:)`'s.
struct AlwaysOnSavedToast: View {
    let copy: AlwaysOnToastCopy
    let isProblem: Bool
    /// The text's own identifier, where design §11 names one ("Nothing to save yet": `alwaysOn.nothingToSave`).
    var textID: String? = nil
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isProblem ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.system(size: 15, weight: .semibold))
                .accessibilityHidden(true)
            Text(copy.text)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(textID ?? "")
            if copy.offersOpen {
                Button(AlwaysOnCopy.toastOpen, action: onOpen)
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier(AX.AlwaysOn.toastOpen)
            }
            if copy.offersDelete {
                Button(AlwaysOnCopy.toastDelete, role: .destructive, action: onDelete)
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Colour.destructive)
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier(AX.AlwaysOn.toastDelete)
            }
        }
        .foregroundStyle(DS.Colour.ink)
        .padding(.leading, 16)
        .padding(.trailing, copy.offersOpen || copy.offersDelete ? 12 : 16)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(copy.text)
        .accessibilityValue(copy.text)
        .accessibilityIdentifier(AX.AlwaysOn.toast)
    }
}

extension View {
    /// Shows always-on's last toast over this view's top (or bottom) edge until it times out, or until Open or Delete is
    /// chosen. `onOpen` goes to the saved recording (the iPhone's router, or the Mac's selection); Delete removes it the
    /// way the Library does. A suppressed host shows nothing (the Library while the panel, which shows its own, is
    /// open). The panel puts it at the bottom, so it never covers the panel's own header and Close button.
    func alwaysOnToast(isSuppressed: Bool = false, edge: VerticalEdge = .top,
                       onOpen: @escaping (UUID) -> Void) -> some View {
        modifier(AlwaysOnToastHost(isSuppressed: isSuppressed, edge: edge, onOpen: onOpen))
    }
}

/// Several views may host the toast (the iPhone Library, the panel, Settings; the Mac's main and Settings windows):
/// each shows `lastToast` while it is on screen, and the first to time out clears it for all. A host that comes on
/// screen after the toast's time has passed (`AlwaysOnController.isFresh`) clears it instead of showing it late.
private struct AlwaysOnToastHost: ViewModifier {
    let isSuppressed: Bool
    let edge: VerticalEdge
    let onOpen: (UUID) -> Void

    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var deleteError: String?
    /// The toast this host has begun showing: it keeps it for its full time, however old it is by then.
    @State private var shownID: UUID?

    func body(content: Content) -> some View {
        let alwaysOn = env.alwaysOn
        content
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if !isSuppressed, let toast = alwaysOn.lastToast {
                    if toast.id == shownID || alwaysOn.isFresh(toast, voiceOver: voiceOver) {
                        let copy = toast.copy(platform: alwaysOn.platform)
                        AlwaysOnSavedToast(copy: copy, isProblem: toast.recordingID == nil && toast.kind != .nothingToSave,
                                           textID: toast.kind == .nothingToSave ? AX.AlwaysOn.nothingToSave : nil,
                                           onOpen: { open(toast) }, onDelete: { delete(toast) })
                            .padding(.horizontal, 16)
                            .padding(edge == .top ? .top : .bottom, 8)
                            .frame(maxWidth: 520)
                            .transition(.move(edge: edge == .top ? .top : .bottom).combined(with: .opacity))
                            .task(id: toast.id) {
                                shownID = toast.id
                                let seconds = AlwaysOnToast.displaySeconds(copy, voiceOver: voiceOver)
                                try? await Task.sleep(for: .seconds(seconds))
                                guard !Task.isCancelled else { return }
                                clear(toast)
                            }
                    } else {
                        // Set while no host was on screen and its time has passed: never shown late.
                        Color.clear
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true)
                            .task(id: toast.id) { clear(toast) }
                    }
                }
            }
            .animation(.snappy, value: alwaysOn.lastToast?.id)
            .alert("Couldn't delete", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } }),
                   presenting: deleteError) { _ in
                Button("OK", role: .cancel) {}
            } message: { message in
                Text(message)
            }
    }

    private func clear(_ toast: AlwaysOnToast) {
        if env.alwaysOn.lastToast?.id == toast.id { env.alwaysOn.lastToast = nil }
    }

    private func open(_ toast: AlwaysOnToast) {
        clear(toast)
        if let id = toast.recordingID { onOpen(id) }
    }

    /// The Library's delete (`AppEnvironment.deleteRecording`): processing cancelled, the row, its speakers and audio.
    private func delete(_ toast: AlwaysOnToast) {
        clear(toast)
        guard let id = toast.recordingID else { return }
        Task {
            do { try await env.deleteRecording(id) } catch { deleteError = LibraryErrors.message(for: error) }
        }
    }
}
