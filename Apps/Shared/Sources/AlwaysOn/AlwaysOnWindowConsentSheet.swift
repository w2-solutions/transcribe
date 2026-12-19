import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Mac: shown before "Keep sound for" is raised above an hour (issue #109, approved by Liam 2026-12-19): that up to a
/// day or 7 days of sound, other people's speech included, stays on this Mac, that nothing is processed until it is
/// saved, and the law (`AlwaysOnCopy.windowConsentParagraphs`). Asked every time the window is raised; lowering it
/// never asks.
///
/// Not Now is the default (Return), and Esc closes it too: keeping more sound needs a click on "Keep for 1 Day".
struct AlwaysOnWindowConsentSheet: View {
    let window: AlwaysOnWindow
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(DS.Colour.accent)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(DS.Colour.accent.opacity(0.12)))
                        .accessibilityHidden(true)
                    Text(AlwaysOnCopy.windowConsentTitle(window))
                        .font(DS.Typo.panelTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(AlwaysOnCopy.windowConsentParagraphs(window).enumerated()), id: \.offset) { _, text in
                        Text(text)
                            .font(DS.Typo.subheadline)
                            .foregroundStyle(DS.Colour.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            PrimaryButton(AlwaysOnCopy.consentNotNow) { dismiss() }
                .keyboardShortcut(.defaultAction)
                .padding(.top, 8)
                .accessibilityIdentifier(AX.AlwaysOn.windowConsentNotNow)
            LinkButton(AlwaysOnCopy.windowConsentConfirm(window), font: .subheadline.weight(.semibold)) {
                onConfirm()
                dismiss()
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
            .accessibilityIdentifier(AX.AlwaysOn.windowConsentConfirm)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 8)
        #if os(macOS)
        .onExitCommand { dismiss() }
        #endif
        .presentationDetents([.large])
        .sheetSizing(minWidth: 460, minHeight: 420)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.AlwaysOn.windowConsentSheet)
    }
}
