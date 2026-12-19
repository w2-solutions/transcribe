import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// Settings → Always-on on the Mac (board S-Mac-AlwaysOn of the glass build, 2026-12-19; `settings-glass.md`,
/// `always-on.md`): the shared section (the switch, its status and footnotes: `AlwaysOnSettingsSection`), then what
/// the Mac adds: "It pauses by itself" (the list), what is never done with the kept sound, and the note about
/// recording people without their agreement, both in the consent sheet's own words (`AlwaysOnCopy.consentParagraphs`).
///
/// The board's "While it’s on" card (Save the last…, Keep going) is not here: saving and Keep going stay on the Now
/// card and the menu bar item, where they are today.
struct MacSettingsAlwaysOnPane: View {
    static let pausesHeading = "It pauses by itself"
    /// When always-on pauses on a Mac (`always-on.md`).
    static let pauses = [
        "While you record or dictate",
        "While the Mac sleeps",
        "While another user is using this Mac",
        "In Low Power Mode",
        "When the Mac is hot",
        "With under 1 GB of free space",
    ]

    private static let columns = [GridItem(.flexible(), spacing: 16, alignment: .leading),
                                  GridItem(.flexible(), spacing: 16, alignment: .leading)]

    var body: some View {
        let paragraphs = AlwaysOnCopy.consentParagraphs(platform: .mac, musicVerified: true)
        VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
            AlwaysOnSettingsSection()
            SectionHeading(Self.pausesHeading, style: .list)
            pausesCard
            // "Nothing is turned into text, synced, used to learn voices or shared with AI apps until you save it. …"
            if paragraphs.count > 2 {
                ListFootnote(paragraphs[2], id: AX.MacSettings.alwaysOnNothing)
            }
            if let law = paragraphs.last {
                lawNote(law)
            }
        }
    }

    private var pausesCard: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 8) {
            ForEach(Self.pauses, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(DS.Colour.tertiary)
                        .frame(width: 5, height: 5)
                        .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + 3 }
                        .accessibilityHidden(true)
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(DS.Colour.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.pausesHeading)
        .accessibilityIdentifier(AX.MacSettings.alwaysOnPauses)
    }

    /// The amber note (a warning, the only amber on the pane).
    private func lawNote(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.Colour.warning)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colour.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier(AX.MacSettings.alwaysOnLaw)
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colour.warning.opacity(0.10))
        }
    }
}
