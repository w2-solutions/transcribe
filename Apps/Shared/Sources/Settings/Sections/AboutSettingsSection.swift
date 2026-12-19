import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → About.
/// - iPhone (redesign §2.6): Speech models, Privacy (a tap shows how data is stored), Acknowledgements,
///   Troubleshooting (its own page) and Version.
/// - Mac (§3.7, the About tab): Privacy and Acknowledgements… (a sheet). The Mac shows the models in the Recording
///   tab, the version in Updates, and the troubleshooting rows in a card of their own.
struct AboutSettingsSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var privacyExpanded: Bool
    #if os(macOS)
    @State private var isShowingAcknowledgements = false
    #endif

    /// `expandsPrivacy` opens the privacy detail from the start (the Mac's About tab shows it expanded, spec 3.7).
    init(expandsPrivacy: Bool = false) {
        _privacyExpanded = State(initialValue: expandsPrivacy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("About")
            SettingsCard {
                #if !os(macOS)
                ModelSettingsRow()
                #endif
                privacy
                acknowledgements
                #if !os(macOS)
                Button { router.path.append(.settingsPage(.troubleshooting)) } label: {
                    ValueRow(systemImage: "wrench.and.screwdriver", tint: .neutral, title: "Troubleshooting", value: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Settings.troubleshootingRow)
                // On the Mac the version sits in Settings → Updates.
                ValueRow(systemImage: "info.circle", tint: .neutral, title: "Version", value: Self.versionText, accessory: .none)
                    .accessibilityIdentifier(AX.Settings.versionRow)
                #endif
            }
        }
        #if os(macOS)
        .sheet(isPresented: $isShowingAcknowledgements) {
            NavigationStack {
                AttributionsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { isShowingAcknowledgements = false } }
                    }
            }
            .frame(minWidth: 520, minHeight: 480)
        }
        #endif
    }

    private var privacy: some View {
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
                    .padding(.leading, Self.detailInset)
                    .padding(.trailing, 16)
                    .padding(.bottom, 14)
                    .transition(.opacity)
                    .accessibilityIdentifier(AX.Settings.privacyDetail)
            }
        }
    }

    private var acknowledgements: some View {
        Button {
            #if os(macOS)
            isShowingAcknowledgements = true
            #else
            router.path.append(.attributions)
            #endif
        } label: {
            ValueRow(systemImage: "heart.text.square", tint: .neutral, title: Self.acknowledgementsTitle, value: nil,
                     accessory: Self.acknowledgementsAccessory)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AX.Settings.acknowledgementsRow)
    }

    #if os(macOS)
    private static let acknowledgementsTitle = "Acknowledgements…"
    private static let acknowledgementsAccessory = ValueRow.Accessory.none
    /// The Mac's rows have no icon tiles (Mac density), so the detail lines up with the row title.
    private static let detailInset: CGFloat = 12
    #else
    private static let acknowledgementsTitle = "Acknowledgements"
    private static let acknowledgementsAccessory = ValueRow.Accessory.chevron
    private static let detailInset: CGFloat = 58
    #endif

    /// "1.0 (1)"
    static var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

/// The closing line of Settings: "All audio is processed on this device." (`settings.footer`), set as the footnotes
/// are (13 pt on the iPhone, 12 on the Mac, where the text style alone is 10).
struct SettingsFooter: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock").font(.system(size: 12, weight: .semibold))
            Text("All audio is processed on this device.")
        }
        .modifier(SettingsListSubtitleFont())
        .foregroundStyle(DS.Colour.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AX.Settings.footer)
    }
}
