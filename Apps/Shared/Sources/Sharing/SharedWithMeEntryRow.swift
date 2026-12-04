import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Library's entry to Shared with me (iPhone, `sharing-ui.md` "Recipient screens"): one row at the top of the
/// list while this account has a sender: "Shared with me", "From Sam and Priya", the unseen dot while any copy is
/// unseen, and a chevron. Value `unseen` or `seen`.
struct SharedWithMeEntryRow: View {
    let shared: SharedWithMeCoordinator
    let onOpen: () -> Void

    var body: some View {
        // The coordinator's kept lists (built once per change): this row redraws with the Library, and must load no
        // copy's transcript to do so. One name per sender, as `SharedListModel.entrySummary`.
        let sections = shared.sections()
        let unseen = shared.hasUnseen
        let title = SharingCopy(platform: .current).sharedWithMe
        let summary = SharingCopy.from(sections.map(\.name))
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Image(systemName: "person.2")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(DS.Typo.listTitle).foregroundStyle(DS.Colour.ink)
                    Text(summary).font(DS.Typo.listMeta).foregroundStyle(DS.Colour.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if unseen {
                    Circle().fill(DS.Colour.accent).frame(width: 8, height: 8)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ", " + summary)
        .accessibilityValue(unseen ? "unseen" : "seen")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AX.SharedWithMe.entry)
        // UI tests' `listed`: the senders whose copies have arrived (the rows kept from before show first, with none).
        .onChange(of: sections.filter { !$0.items.isEmpty }.count, initial: true) { _, n in
            SharingTestStates.entrySenders = n
        }
        .onDisappear { SharingTestStates.entrySenders = 0 }
    }
}
