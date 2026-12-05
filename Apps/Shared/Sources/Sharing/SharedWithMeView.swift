import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

extension Array where Element == SharedSection {
    /// Every item across the sections, in list order: the `<i>` of `sharedWithMe.card.<i>` and of `shared:<n>`.
    var allItems: [SharedItem] { flatMap(\.items) }

    /// The index across sections of each section's first item.
    var firstIndexes: [Int] {
        var next = 0
        return map { section in defer { next += section.items.count }; return next }
    }
}

/// The iPhone's Shared with me screen (`sharing-ui.md` "Lists"): a section per sender (by name) with ⋯ Stop
/// Receiving…, their copies newest first (`SharedRecordingRow`), "Nothing shared by Sam yet." for a sender with none,
/// and "Checking iCloud…" while iCloud gives no account (copies stay; nothing is removed then). A tap opens the copy
/// and marks it seen. Stopping receiving asks, then the section goes and the root says "You stopped receiving
/// recordings from Sam."; when no sender is left the screen closes (`Router.dropGoneShared`).
struct SharedWithMeView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var leaving: SharedSection?
    @State private var errorText: String?

    var body: some View {
        Group {
            if let shared = env.sharedWithMe {
                list(shared)
            } else {
                Color.clear
            }
        }
        .screenBackground()
        .navigationTitle(SharingCopy(platform: .current).sharedWithMe)
        .largeNavigationTitle()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.SharedWithMe.screen)
    }

    private func list(_ shared: SharedWithMeCoordinator) -> some View {
        let sections = shared.sections()
        let firsts = sections.firstIndexes
        return List {
            if shared.signedOut {
                note(SharingCopy.accountNotReady, id: AX.SharedWithMe.signedOut)
            }
            if let errorText {
                note(errorText, id: AX.SharedWithMe.error)
            }
            ForEach(Array(sections.enumerated()), id: \.element.id) { s, section in
                Section {
                    if section.items.isEmpty {
                        Text(SharingCopy.nothingYet(section.name))
                            .font(DS.Typo.listBody)
                            .foregroundStyle(DS.Colour.secondary)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .accessibilityIdentifier(AX.SharedWithMe.senderEmpty(s))
                            .plainSharedRow()
                    }
                    ForEach(Array(section.items.enumerated()), id: \.element.id) { j, item in
                        SharedRecordingRow(item: item, index: firsts[s] + j, metrics: .phone) { open(item, shared) }
                            .plainSharedRow()
                    }
                } header: {
                    header(section, index: s)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .refreshable { await shared.fetchNow() }
        .confirmationDialog(leaving.map { SharingCopy.leaveTitle($0.name) } ?? "",
                            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible, presenting: leaving) { section in
            Button(SharingCopy.stopReceiving, role: .destructive) { leave(section, shared) }
                .accessibilityIdentifier(AX.SharedWithMe.leaveConfirm)
            Button(SharingCopy.cancel, role: .cancel) {}
        } message: { section in
            Text(SharingCopy(platform: .current).leaveMessage(section.name))
        }
    }

    private func header(_ section: SharedSection, index s: Int) -> some View {
        HStack(spacing: 8) {
            Text(section.name)
                .font(DS.Typo.sectionHeader)
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityIdentifier(AX.SharedWithMe.sender(s))
            Spacer(minLength: 8)
            Menu {
                Button(SharingCopy.stopReceivingButton, role: .destructive) { leaving = section }
                    .accessibilityIdentifier(AX.SharedWithMe.senderLeave(s))
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DS.Colour.secondary)
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(SharingCopy.stopReceivingButton)
            .accessibilityIdentifier(AX.SharedWithMe.senderMenu(s))
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .accessibilityIdentifier(id)
            .plainSharedRow()
    }

    private func open(_ item: SharedItem, _ shared: SharedWithMeCoordinator) {
        shared.markSeen(key: item.key)
        router.path.append(.sharedRecording(item.key))
    }

    /// Stop Receiving from every zone this owner shares with the account (usually one).
    private func leave(_ section: SharedSection, _ shared: SharedWithMeCoordinator) {
        Task {
            do {
                // Only a leave that was sent says "You stopped…" (a sender withdrawn meanwhile was not left).
                var left = false
                for zone in section.zoneNames {
                    if try await shared.leave(ownerKey: section.ownerKey, zoneName: zone) { left = true }
                }
                errorText = nil
                if left { SharingNavigation.shared.showLeft(section.name) }
            } catch {
                errorText = SharingCopy.couldntLeave
            }
        }
    }
}

private extension View {
    /// A clear, separator-less List row with no insets of its own.
    func plainSharedRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}
