import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The right pane for a selected unnamed voice (`people.md` "Mac People"): who it is so far ("Priya?" or
/// "Speaker 3"), when and where it was heard, and the three things to do with it. Naming opens the existing Name sheet
/// (`NameSpeakerSheet`, over the window) rather than drawing it inline, so naming stays one screen with one set of
/// rules; Discard Voice discards at once with Undo in the list's toast.
struct MacUnnamedVoicePane: View {
    let voice: PeopleListModel.UnnamedVoice
    let subtitle: String
    let recordingTitle: String?
    let onName: () -> Void
    let onOpenRecording: () -> Void
    let onDiscard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                PersonDisc(initial: nil, slot: voice.slot, diameter: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text(voice.title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(DS.Colour.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityValue(voice.title)
                        .accessibilityIdentifier(AX.People.MacUnnamed.title)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityIdentifier(AX.People.MacUnnamed.subtitle)
                        .staticTextOnMac()
                    if let recordingTitle {
                        Text(MacPeopleModel.fromRecording(recordingTitle))
                            .font(.system(size: 12))
                            .foregroundStyle(DS.Colour.secondary)
                            .lineLimit(1)
                            .accessibilityIdentifier(AX.People.MacUnnamed.source)
                            .staticTextOnMac()
                    }
                }
                Spacer(minLength: 0)
            }

            // The kit's pills, as the person page's buttons (board M-People): Name… is the pane's one accent action,
            // and Discard Voice is red (a bordered button drew it in the accent).
            HStack(spacing: 8) {
                Button("Name…", action: onName)
                    .buttonStyle(PillButtonStyle(.primary))
                    .accessibilityLabel("Name \(voice.title)")
                    .accessibilityIdentifier(AX.People.MacUnnamed.name)
                Button("Open Recording", action: onOpenRecording)
                    .buttonStyle(PillButtonStyle(.neutral))
                    .accessibilityIdentifier(AX.People.MacUnnamed.openRecording)
                Spacer(minLength: 8)
                Button("Discard Voice", role: .destructive, action: onDiscard)
                    .buttonStyle(PillButtonStyle(.destructive))
                    .accessibilityIdentifier(AX.People.MacUnnamed.discard)
            }

            Text(MacPeopleModel.discardNote(voice))
                .font(.system(size: 12))
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.People.MacUnnamed.discardNote)
                .staticTextOnMac()

            Spacer(minLength: 0)
        }
        .padding(MacPeopleMetrics.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.People.MacUnnamed.pane)
    }
}

/// The Discard toast at the bottom of the list: "Discarded “Speaker 3”" and Undo, on glass (it floats). Shown for
/// `MacPeopleModel.undoSeconds` by `MacPeopleView`.
struct MacDiscardToast: View {
    let text: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "trash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .accessibilityValue(text)
                .accessibilityIdentifier(AX.People.discardToastText)
                .staticTextOnMac()
            Button("Undo", action: onUndo)
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.accentText)
                .frame(minHeight: DS.Space.hit)
                .contentShape(Rectangle())
                .accessibilityIdentifier(AX.People.discardUndo)
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(minHeight: 36)
        .glassEffect(.regular, in: Capsule(style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text)
        .accessibilityIdentifier(AX.People.discardToast)
    }
}
