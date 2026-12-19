import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The ⋯ menu of a transcript (redesign §2.3.1, §2.3.4; regrouped in the glass build of 2026-12-19, see `items`). Ready and failed: Find in transcript, Rename… (starts the
/// title's in-place edit), Tags…, Name speakers… (while a voice has no name), Hide filler words, Summarise again (while
/// this device can make the summary; "Summarise again with" a submenu of its ready models when it has two or more), Chat about this recording (with turns), Share audio… (with local audio) and
/// Delete recording. Processing: Rename…, Tags… and Delete recording. Copy and Share live in the Copy
/// control beside it.
struct TranscriptMoreMenu: View {
    enum Layout { case ready, processing }

    let layout: Layout
    /// "Name speakers…" shows only while a voice in this recording has no name.
    var showsNameSpeakers: Bool = false
    var hideFillers: Binding<Bool>? = nil
    /// Nil when the audio is not on this device (not in iCloud, not downloaded yet, or not syncing here): no "Share audio".
    var audioURL: URL? = nil
    let shareTitle: String
    var onFind: () -> Void = {}
    let onRename: () -> Void
    let onTags: () -> Void
    var onNameSpeakers: () -> Void = {}
    /// The ready recording whose ⋯ Summarise again this menu may offer: shown only while this device can make its
    /// summary and is not making it now (`SummarySectionModel.offersSummariseAgain`, read here, in the menu's own body,
    /// so it follows the summary jobs as they start and end). Nil: never.
    var summaryRecording: Recording? = nil
    /// "Chat about this recording" (`summaries-ui.md` "Decisions: chat UI"): the ready layout with turns. Nil: not
    /// offered. It opens the panel even when chat can't run here; the panel then says why.
    var onChat: (() -> Void)? = nil
    /// False while the recording is still being captured: deleting it would pull the file from under the recorder
    /// (the recording screen's Discard is the way to throw it away).
    var canDelete: Bool = true
    let onDelete: () -> Void

    /// Mac (glass build of 2026-12-19): drawn as a `GlassToolbarLabel`, for use inside a `GlassToolbarGroup`.
    var glass: Bool = false
    /// AI ▸ Find Sections (`tag-sections.md`): nil hides it (too short a recording, no models, the processing layout).
    var onFindSections: (() -> Void)? = nil
    /// Find Sections is running for this recording: the item reads "Finding sections…" and is disabled.
    var findingSections: Bool = false

    @Environment(AppEnvironment.self) private var env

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
            .accessibilityIdentifier(AX.Transcript.moreButton)
        } else {
            Menu {
                items
            } label: {
                Label("More options", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
            .help("More Options")
            .accessibilityLabel("More options")
            .accessibilityIdentifier(AX.Transcript.moreButton)
        }
    }

    /// The items, in the glass build's order (board M-Transcript-Menus): Find in Transcript, Rename…, Tags…, Name
    /// Speakers…, Hide Filler Words; the "AI" submenu (Redo Summary, Tags and Space; Summarise Again, or Summarise
    /// Again With its models; Find Sections); Chat About This Recording and Share Audio…; Delete Recording…. Every
    /// item the menu had is still here, under the same id.
    @ViewBuilder private var items: some View {
        if layout == .ready {
            Button(title("Find in transcript", mac: "Find in Transcript"), systemImage: "magnifyingglass", action: onFind)
                .accessibilityIdentifier(AX.Transcript.searchButton)
        }
        Button("Rename…", systemImage: "pencil", action: onRename)
            .accessibilityIdentifier(AX.Transcript.Menu.rename)
        Button("Tags…", systemImage: "face.smiling", action: onTags)
            .accessibilityIdentifier(AX.Transcript.Menu.tags)
        if layout == .ready {
            if showsNameSpeakers {
                Button(title("Name speakers…", mac: "Name Speakers…"), systemImage: "person.2", action: onNameSpeakers)
                    .accessibilityIdentifier(AX.Transcript.nameSpeakersButton)
            }
            if let hideFillers {
                Toggle(isOn: hideFillers) {
                    Label(title("Hide filler words", mac: "Hide Filler Words"), systemImage: "text.badge.minus")
                }
                .accessibilityIdentifier(AX.Transcript.Menu.hideFillers)
            }
            aiMenu
            if onChat != nil || audioURL != nil {
                Divider()
            }
            if let onChat {
                Button(SummaryCopy().chatAboutThisRecording, systemImage: "bubble.left.and.text.bubble.right",
                       action: onChat)
                    .accessibilityIdentifier(AX.Transcript.Menu.chat)
            }
            if let audioURL {
                ShareLink(item: audioURL, preview: SharePreview(shareTitle)) {
                    Label(title("Share audio…", mac: "Share Audio…"), systemImage: "waveform")
                }
                .accessibilityIdentifier(AX.Transcript.Menu.shareAudio)
            }
        }
        if canDelete {
            Divider()
            Button(title("Delete recording", mac: "Delete Recording…"), systemImage: "trash", role: .destructive,
                   action: onDelete)
                .accessibilityIdentifier(AX.Transcript.Menu.delete)
        }
    }

    /// "AI ▸": what a model does again for this recording. Left out when it would be empty (no model ready here and
    /// no Find Sections).
    @ViewBuilder private var aiMenu: some View {
        let jobs = env.summaries
        let menu = summaryRecording.flatMap { recording in jobs.map { $0.modelMenu(status: $0.viewStatus(of: recording)) } }
        let offersSummary = menu.map { $0.moreMenu != .none } ?? false
        if offersSummary || onFindSections != nil {
            Divider()
            Menu {
                if let recording = summaryRecording, let jobs, let menu {
                    if jobs.offersRedo(recording) { redo(recording, jobs: jobs, menu: menu) }
                    summariseAgain(recording, jobs: jobs, menu: menu)
                }
                if let onFindSections {
                    Button(findingSections ? SectionCopy.findingSections : SectionCopy.findSections,
                           systemImage: "sparkles", action: onFindSections)
                        .disabled(findingSections)
                        .accessibilityIdentifier(AX.Transcript.Menu.findSections)
                }
            } label: {
                Label("AI", systemImage: "sparkles")
            }
            .accessibilityIdentifier(AX.Transcript.Menu.ai)
        }
    }

    private func title(_ phone: String, mac: String) -> String { CopyControl.title(phone, mac: mac) }

    /// ⋯ Summarise again (`SummaryModelMenu.moreMenu`): one plain item with exactly one ready model on this device (the
    /// list's order, as before); a submenu "Summarise again with" listing them with two or more, the model that made
    /// the summary checked; nothing while the summary can't be made again here.
    @ViewBuilder
    private func summariseAgain(_ recording: Recording, jobs: SummaryJobs, menu: SummaryModelMenu) -> some View {
        let copy = SummaryCopy()
        switch menu.moreMenu {
        case .none:
            EmptyView()
        case .single:
            Button(copy.summariseAgain, systemImage: "arrow.clockwise") {
                jobs.summariseNow(recording.id)
            }
            .accessibilityIdentifier(AX.Transcript.Menu.summariseAgain)
        case .submenu:
            Menu {
                ForEach(Array(menu.items.enumerated()), id: \.element.id) { i, item in
                    Button {
                        jobs.summariseNow(recording.id, with: item.row)
                    } label: {
                        if item.isCurrent {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                    .accessibilityIdentifier(AX.Transcript.Menu.summariseWith(i))
                }
            } label: {
                Label(copy.summariseAgainWith, systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier(AX.Transcript.Menu.summariseAgainWith)
        }
    }

    /// ⋯ Redo Summary, Tags and Space (`redo-pass.md`): the summary again, then tags, space and sections picked again,
    /// shown step by step on the Summary card. One plain item with one ready model here; "Redo with" its models with
    /// two or more, as Summarise again.
    @ViewBuilder
    private func redo(_ recording: Recording, jobs: SummaryJobs, menu: SummaryModelMenu) -> some View {
        switch menu.moreMenu {
        case .none:
            EmptyView()
        case .single:
            Button(title(AIPassCopy.redoPhone, mac: AIPassCopy.redo), systemImage: "wand.and.sparkles") {
                jobs.redoAll(recording.id)
            }
            .help(AIPassCopy.redoHint)
            .accessibilityHint(AIPassCopy.redoHint)
            .accessibilityIdentifier(AX.Transcript.Menu.redo)
        case .submenu:
            Menu {
                ForEach(Array(menu.items.enumerated()), id: \.element.id) { i, item in
                    Button {
                        jobs.redoAll(recording.id, with: item.row)
                    } label: {
                        if item.isCurrent {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                    .accessibilityIdentifier(AX.Transcript.Menu.redoWithModel(i))
                }
            } label: {
                Label(title(AIPassCopy.redoPhone, mac: AIPassCopy.redo), systemImage: "wand.and.sparkles")
            }
            .accessibilityHint(AIPassCopy.redoHint)
            .accessibilityIdentifier(AX.Transcript.Menu.redoWith)
        }
    }
}

/// Search field shown under the navigation bar (§6.4 "Search", redesign §2.3.1 "Find in transcript"): "n of m" with
/// previous / next, and a close button (Esc on the Mac).
struct TranscriptSearchBar: View {
    @Binding var query: String
    let countText: String
    let canStep: Bool
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onClose: () -> Void
    /// Bumped by ⌘F or the ⋯ item while the bar is already open: the field takes the focus again.
    var focusRequest: Int = 0
    /// False when the bar opens already holding a Library search's keyword: the keyboard stays down.
    var focusOnAppear = true
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            TextField("Search transcript", text: $query)
                .font(DS.Typo.subheadline)
                .foregroundStyle(DS.Colour.ink)
                .autocorrectionDisabled()
                .inputCapitalization(.never)
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { if canStep { onNext() } }
                .accessibilityIdentifier(AX.Transcript.searchField)
            if !query.isEmpty {
                Text(countText)
                    .font(DS.Typo.meta.monospacedDigit())
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize()
                    .accessibilityIdentifier(AX.Transcript.searchCount)
            }
            stepButton("chevron.up", label: "Previous match", id: AX.Transcript.searchPrevious, action: onPrevious)
            stepButton("chevron.down", label: "Next match", id: AX.Transcript.searchNext, action: onNext)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(DS.Colour.tertiary)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close search")
            .accessibilityIdentifier(AX.Transcript.searchClose)
        }
        .padding(.leading, 14)
        .padding(.trailing, 2)
        .frame(height: 44)
        .background {
            Capsule(style: .continuous).fill(DS.Colour.fieldFill)
                .overlay { Capsule(style: .continuous).strokeBorder(DS.Colour.chipStroke, lineWidth: 1) }
                .shadow(color: DS.Colour.shadow.opacity(0.07), radius: 12, x: 0, y: 6)
        }
        .padding(.horizontal, DS.Space.screenInset)
        .padding(.bottom, 6)
        .onAppear { if focusOnAppear { focused = true } }
        .onChange(of: focusRequest) { focused = true }
    }

    private func stepButton(_ systemImage: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(canStep ? DS.Colour.ink : DS.Colour.tertiary)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canStep)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}
