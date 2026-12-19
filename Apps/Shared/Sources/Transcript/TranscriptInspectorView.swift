import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What the Mac transcript's inspector holds (glass build of 2026-12-19; boards Main, M-Transcript-Info,
/// M-Transcript-Chat): the Summary / Info / Chat control over the chosen tab. It goes inside `GlassInspector`
/// (`MacTranscriptPaneLayout`), which draws the glass; this view draws none and sets no container id.
///
/// `tabs` are the tabs offered, in order (a shared copy has Summary and Chat only; without chat the Chat tab is left
/// out). A stored tab that is not offered shows the first one. Summary and Info scroll; Chat is `ChatPanel`, which
/// scrolls its own messages. The Chat segment carries `AX.Transcript.chatToggle`, the id of the pane header's Chat
/// toggle it replaces.
struct TranscriptInspectorView<Summary: View, Info: View, Chat: View>: View {
    @Binding var tab: TranscriptInspectorTab
    let tabs: [TranscriptInspectorTab]
    let summary: Summary
    let info: Info
    let chat: Chat

    init(tab: Binding<TranscriptInspectorTab>, tabs: [TranscriptInspectorTab], @ViewBuilder summary: () -> Summary,
         @ViewBuilder info: () -> Info, @ViewBuilder chat: () -> Chat) {
        self._tab = tab
        self.tabs = tabs
        self.summary = summary()
        self.info = info()
        self.chat = chat()
    }

    /// The tab on screen: the stored one while it is offered, else the first offered.
    static func shown(_ tab: TranscriptInspectorTab, among tabs: [TranscriptInspectorTab]) -> TranscriptInspectorTab {
        tabs.contains(tab) ? tab : (tabs.first ?? .summary)
    }

    var body: some View {
        let shown = Self.shown(tab, among: tabs)
        VStack(spacing: 0) {
            if tabs.count > 1 {
                CompactSegmentedControl("Inspector", options: tabs,
                                        selection: Binding(get: { shown }, set: { tab = $0 }),
                                        title: { $0.title }, size: .regular, fillsWidth: true,
                                        id: AX.Inspector.tabs,
                                        optionID: { $0 == .chat ? AX.Transcript.chatToggle : AX.Inspector.tab($0.rawValue) },
                                        valueText: { $0.rawValue })
                    .padding(.horizontal, inspectorInset)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
            }
            switch shown {
            case .summary:
                ScrollView {
                    summary
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, inspectorInset)
                        .padding(.vertical, 10)
                }
                .scrollContentBackground(.hidden)
            case .info:
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) { info }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, inspectorInset)
                        .padding(.vertical, 10)
                }
                .scrollContentBackground(.hidden)
            case .chat:
                chat
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The inspector's side inset: the tab control's track, the Summary's and Info's lines and cards, and the Chat tab's
/// field (`ChatPanel`) share one edge. (The Summary and Info content was 14 pt in, 2 pt inside the track above it.)
private let inspectorInset: CGFloat = 12

/// One section of the inspector's Info tab: the kit's heading over its lines.
struct TranscriptInfoSection<Accessory: View, Lines: View>: View {
    let title: String
    let accessory: Accessory
    let lines: Lines

    init(_ title: String, @ViewBuilder accessory: () -> Accessory, @ViewBuilder lines: () -> Lines) {
        self.title = title
        self.accessory = accessory()
        self.lines = lines()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorSectionHeading(title) { accessory }
            lines
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension TranscriptInfoSection where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder lines: () -> Lines) {
        self.init(title, accessory: { EmptyView() }, lines: lines)
    }
}

/// A quiet line of the Info tab (the source, where the audio is).
struct TranscriptInfoLine: View {
    let text: String
    let id: String

    var body: some View {
        Text(text)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(id)
    }
}
