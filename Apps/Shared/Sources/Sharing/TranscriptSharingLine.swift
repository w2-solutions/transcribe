import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The transcript's sharing line, after the tags line (`sharing-ui.md` "Markers"): "Shared with Sam", "Shared with Sam
/// and Priya", "Shared with Sam, Priya and 1 other", with " · Sending…" while a copy is on its way or " · Paused" while
/// one is paused. Shown only while the recording is shared with someone; a tap opens the share sheet.
struct TranscriptSharingLine: View {
    let recordingID: UUID
    let onOpen: () -> Void
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if let owner = env.sync?.sharing, let index = owner.index() {
            let badges = index.badges(recordingID: recordingID)
            if !badges.isEmpty {
                let states = badges.compactMap {
                    owner.copyState(recordingID: recordingID, personID: $0.personID, level: $0.level)
                }
                let flags = ShareCopyState.lineFlags(states)
                let text = SharingCopy.sharedLine(badges.map(\.name), sending: flags.sending, paused: flags.paused)
                Button(action: onOpen) {
                    HStack(spacing: 6) {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(text)
                            .font(DS.Typo.meta)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(DS.Colour.secondary)
                    .phoneHitHeight(drawn: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(text)
                .accessibilityHint(SharingCopy(platform: .current).shareWith)
                .accessibilityIdentifier(AX.Transcript.sharedLine)
            }
        }
    }
}
