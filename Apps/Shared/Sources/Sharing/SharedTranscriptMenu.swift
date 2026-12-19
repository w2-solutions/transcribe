import SwiftData
import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The ⋯ menu of a shared transcript (`sharing-ui.md` "The shared transcript"): Find in transcript and Hide filler words
/// (with a transcript), Summarise Again (while the recipient's own summary may be made again), Chat about this recording
/// (the transcript level or higher, an on-device provider), and Stop Receiving from Sam…. No Rename, Tags, Name
/// speakers, Share audio or Delete: the copy is read-only, and the way out is Stop Receiving.
struct SharedTranscriptMenu: View {
    let hasTranscript: Bool
    let hideFillers: Binding<Bool>
    let senderName: String
    let copy: SharedCopy
    let onFind: () -> Void
    /// Nil: chat is not offered for this copy.
    let onChat: (() -> Void)?
    let onLeave: () -> Void
    /// Mac (glass build of 2026-12-19): drawn as a `GlassToolbarLabel`, for use inside a `GlassToolbarGroup`.
    let glass: Bool

    @Environment(AppEnvironment.self) private var env
    @Query private var own: [ReceivedSummary]

    init(hasTranscript: Bool, hideFillers: Binding<Bool>, senderName: String, copy: SharedCopy,
         onFind: @escaping () -> Void, onChat: (() -> Void)?, onLeave: @escaping () -> Void, glass: Bool = false) {
        self.hasTranscript = hasTranscript
        self.hideFillers = hideFillers
        self.senderName = senderName
        self.copy = copy
        self.onFind = onFind
        self.onChat = onChat
        self.onLeave = onLeave
        self.glass = glass
        let id = ReceivedSummaryID.id(ownerKey: copy.ownerKey, recordingID: copy.recordingID)
        _own = Query(filter: #Predicate<ReceivedSummary> { $0.id == id })
    }

    var body: some View {
        if glass {
            Menu {
                items
            } label: {
                GlassToolbarLabel(systemImage: "ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More Options")
            .accessibilityLabel("More options")
            .accessibilityIdentifier(AX.SharedTranscript.moreButton)
        } else {
            Menu {
                items
            } label: {
                Label("More options", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
            .help("More Options")
            .accessibilityLabel("More options")
            .accessibilityIdentifier(AX.SharedTranscript.moreButton)
        }
    }

    @ViewBuilder private var items: some View {
        if hasTranscript {
            Button(title("Find in transcript", mac: "Find in Transcript"), systemImage: "magnifyingglass",
                   action: onFind)
                .accessibilityIdentifier(AX.SharedTranscript.Menu.find)
            Toggle(isOn: hideFillers) {
                Label(title("Hide filler words", mac: "Hide Filler Words"), systemImage: "text.badge.minus")
            }
            .accessibilityIdentifier(AX.SharedTranscript.Menu.hideFillers)
        }
        // Read in the menu's own body, so it follows the summary jobs as they start and end. The job itself
        // makes nothing for a copy too short to summarise.
        if SharedSummarySection.presentation(env: env, copy: copy, senderName: senderName,
                                             ownData: own.first?.summaryData, eligibility: .eligible)
            .canSummariseAgain {
            Button(SharingCopy.summariseAgain, systemImage: "arrow.clockwise") {
                _ = SharedSummarySection.summarise(env, copy: copy)
            }
            .accessibilityIdentifier(AX.SharedTranscript.Menu.summariseAgain)
        }
        if let onChat {
            Button(SummaryCopy().chatAboutThisRecording, systemImage: "bubble.left.and.text.bubble.right",
                   action: onChat)
                .accessibilityIdentifier(AX.SharedTranscript.Menu.chat)
        }
        Divider()
        Button(SharingCopy.stopReceivingFrom(senderName), systemImage: "person.crop.circle.badge.minus", role: .destructive, action: onLeave)
            .accessibilityIdentifier(AX.SharedTranscript.Menu.leave)
    }

    private func title(_ phone: String, mac: String) -> String { CopyControl.title(phone, mac: mac) }
}
