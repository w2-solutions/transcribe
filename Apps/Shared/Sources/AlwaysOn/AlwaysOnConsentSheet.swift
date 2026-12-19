import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Shown once per device, before the first time always-on is turned on (`settings.alwaysOnConsentShown` false): what
/// stays on, what is kept and for how long, that nothing is processed until it is saved, when it pauses, and the law
/// (`AlwaysOnCopy.consentParagraphs`). Turn On turns it on (`AlwaysOnController.enable`: it asks for the microphone if
/// macOS or iOS has not been asked yet, and on the iPhone for notifications); Not Now closes it with the switch off.
///
/// Return never turns it on: always-on keeps the microphone open, so Turn On needs a click or a tap. Esc is Not Now.
struct AlwaysOnConsentSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var isTurningOn = false

    var body: some View {
        let paragraphs = AlwaysOnCopy.consentParagraphs(platform: env.alwaysOn.platform,
                                                        musicVerified: AlwaysOnAudio.musicVerified,
                                                        window: env.alwaysOn.window)
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: "ear")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(DS.Colour.accent)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(DS.Colour.accent.opacity(0.12)))
                        .accessibilityHidden(true)
                    Text(AlwaysOnCopy.consentTitle)
                        .font(DS.Typo.panelTitle)
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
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
            PrimaryButton(AlwaysOnCopy.consentTurnOn) { turnOn() }
                .disabled(isTurningOn)
                .padding(.top, 8)
                .accessibilityIdentifier(AX.AlwaysOn.consentTurnOn)
            LinkButton(AlwaysOnCopy.consentNotNow, font: .subheadline.weight(.semibold)) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(isTurningOn)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .accessibilityIdentifier(AX.AlwaysOn.consentNotNow)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 8)
        .presentationDetents([.large])
        .interactiveDismissDisabled(isTurningOn)
        .sheetSizing(minWidth: 480, minHeight: 560)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.AlwaysOn.consentSheet)
    }

    /// The setting on and the consent marked seen, then the permission prompts (in front), then listening.
    private func turnOn() {
        guard !isTurningOn else { return }
        isTurningOn = true
        Task {
            await env.alwaysOn.enable()
            isTurningOn = false
            dismiss()
        }
    }
}
