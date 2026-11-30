import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → About: Acknowledgements, Privacy (a tap shows how data is stored) and, on the iPhone, the version (the
/// Mac shows it in Settings → Updates).
struct AboutSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var privacyExpanded: Bool

    /// `expandsPrivacy` opens the privacy detail from the start (the Mac's About tab shows it expanded, spec 3.7).
    init(expandsPrivacy: Bool = false) {
        _privacyExpanded = State(initialValue: expandsPrivacy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("About").padding(.top, 14).padding(.bottom, 6)
            SettingsCard {
                Button { router.path.append(.attributions) } label: {
                    ValueRow(systemImage: "heart.text.square", tint: .neutral, title: "Acknowledgements", value: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Settings.acknowledgementsRow)
                VStack(alignment: .leading, spacing: 0) {
                    Button { withAnimation(.snappy) { privacyExpanded.toggle() } } label: {
                        ValueRow(systemImage: "lock.shield", tint: .neutral, title: "Privacy", value: env.copy.privacyValue,
                                 accessory: .none)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(privacyExpanded ? "Expanded" : "Collapsed")
                    .accessibilityHint("Shows how your data is stored")
                    .accessibilityIdentifier(AX.Settings.privacyRow)
                    if privacyExpanded {
                        Text(env.copy.privacyDetail)
                            .font(DS.Typo.meta)
                            .lineSpacing(3)
                            .foregroundStyle(DS.Colour.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 58)
                            .padding(.trailing, 16)
                            .padding(.bottom, 14)
                            .transition(.opacity)
                            .accessibilityIdentifier(AX.Settings.privacyDetail)
                    }
                }
                #if !os(macOS)
                // On the Mac the version sits in Settings → Updates.
                ValueRow(systemImage: "info.circle", tint: .neutral, title: "Version", value: Self.versionText, accessory: .none)
                    .accessibilityIdentifier(AX.Settings.versionRow)
                #endif
            }
        }
    }

    /// "1.0 (1)"
    static var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

/// The closing line of Settings: "All audio is processed on this device." (`settings.footer`).
struct SettingsFooter: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock").font(.system(size: 12, weight: .semibold))
            Text("All audio is processed on this device.")
        }
        .font(DS.Typo.meta)
        .foregroundStyle(DS.Colour.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Settings.footer)
    }
}
