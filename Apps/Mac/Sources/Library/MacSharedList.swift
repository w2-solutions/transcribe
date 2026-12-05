import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The list column for a "Shared with Me" sender (`sharing-ui.md` "Lists"): "From Sam · 3 recordings", then their
/// copies newest first (`SharedRecordingRow`), "Nothing shared by Sam yet." with none, and "Checking iCloud…" while
/// iCloud gives no account. No search in v1. A click selects a copy (`MacSelection.sharedCopy`) and marks it seen; the
/// detail column shows it. The list takes the keyboard focus, as `MacRecordingList` does: ↑ and ↓ move the selection
/// (and open the copy, as a click does; final review). A selected copy that goes is deselected.
struct MacSharedList: View {
    let ownerKey: String
    @Environment(AppEnvironment.self) private var env
    @Environment(MacSelection.self) private var selection
    @FocusState private var listFocused: Bool

    var body: some View {
        let sections = env.sharedWithMe?.sections() ?? []
        let index = sections.firstIndex { $0.ownerKey == ownerKey }
        let section = index.map { sections[$0] }
        let first = index.map { sections.firstIndexes[$0] } ?? 0
        VStack(alignment: .leading, spacing: 0) {
            if let section {
                Text(SharingCopy.listHeader(section.name, count: section.items.count))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(AX.SharedWithMe.macListHeader)
                    .staticTextOnMac()
            }
            if env.sharedWithMe?.signedOut == true {
                Text(SharingCopy.accountNotReady)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier(AX.SharedWithMe.signedOut)
                    .staticTextOnMac()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if let section, section.items.isEmpty {
                            Text(SharingCopy.nothingYet(section.name))
                                .font(DS.Typo.listBody)
                                .foregroundStyle(DS.Colour.secondary)
                                .padding(.horizontal, 16)
                                .padding(.top, 12)
                                .accessibilityIdentifier(AX.SharedWithMe.senderEmpty(index ?? 0))
                                .staticTextOnMac()
                        }
                        ForEach(Array((section?.items ?? []).enumerated()), id: \.element.id) { j, item in
                            SharedRecordingRow(item: item, index: first + j, metrics: .mac,
                                               isSelected: selection.sharedCopy == item.key) { open(item) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onMoveCommand { direction in move(direction, in: section?.items ?? [], proxy: proxy) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SharedWithMe.macList)
        .onChange(of: env.sharedWithMe?.revision) { _, _ in
            guard let key = selection.sharedCopy, env.sharedWithMe?.copy(key: key) == nil else { return }
            selection.sharedCopy = nil
        }
    }

    private func open(_ item: SharedItem) {
        selection.sharedCopy = item.key
        env.sharedWithMe?.markSeen(key: item.key)
        listFocused = true
    }

    /// ↑ and ↓ move through the sender's copies (the first with none chosen), opening each and marking it seen.
    private func move(_ direction: MoveCommandDirection, in items: [SharedItem], proxy: ScrollViewProxy) {
        let step: Int
        switch direction {
        case .up: step = -1
        case .down: step = 1
        default: return
        }
        guard !items.isEmpty else { return }
        let next = items.firstIndex { $0.key == selection.sharedCopy }
            .map { Swift.min(Swift.max($0 + step, 0), items.count - 1) } ?? 0
        open(items[next])
        proxy.scrollTo(items[next].id)
    }
}
