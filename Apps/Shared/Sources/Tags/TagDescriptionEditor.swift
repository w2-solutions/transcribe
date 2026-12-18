import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// A tag's description in Manage Tags' detail (V13, `tag-sections.md`): a short text field the user can type in
/// (saved when the field loses focus or on Return), who wrote it, and Write with AI / Rewrite with AI.
struct TagDescriptionEditor: View {
    let tag: Tag

    @Environment(AppEnvironment.self) private var env
    @State private var text = ""
    @State private var message: String?
    @FocusState private var focused: Bool

    private var stored: TagDescription? { tag.storedDescription }
    private var writing: Bool { env.summaries?.describing == tag.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(TagCopy.descriptionLabel)
                .font(DS.Typo.listMeta.weight(.semibold))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityAddTraits(.isHeader)
            TextField(TagCopy.descriptionPlaceholder, text: $text, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.plain)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.ink)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DS.Colour.neutralFill))
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, now in if !now { commit() } }
                .onChange(of: text) { _, new in
                    // Return types a new line in a field that grows on the iPhone: a description is one paragraph, so
                    // it saves instead.
                    if new.contains(where: \.isNewline) {
                        let parts = new.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                        text = String(parts.filter { !$0.isEmpty }.joined(separator: " ").prefix(TagDescription.maxLength))
                        commit()
                        focused = false
                    } else if new.count > TagDescription.maxLength { text = String(new.prefix(TagDescription.maxLength)) }
                }
                .disabled(writing)
                .accessibilityIdentifier(AX.Tags.detailDescription)
            HStack(spacing: 12) {
                if let stored, !stored.isEmpty {
                    Text(stored.byHand ? TagCopy.writtenByYou : TagCopy.writtenByAI(stored.updatedAt))
                        .font(DS.Typo.listMeta)
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityIdentifier(AX.Tags.detailDescriptionBy)
                }
                Spacer(minLength: 0)
                if env.summaries != nil {
                    Button(writing ? TagCopy.writingWithAI
                                   : (stored?.isEmpty == false ? TagCopy.rewriteWithAI : TagCopy.writeWithAI),
                           systemImage: "sparkles", action: write)
                        .disabled(writing)
                        #if os(macOS)
                        .buttonStyle(.link)
                        #else
                        .buttonStyle(.borderless)
                        #endif
                        .font(DS.Typo.listMeta)
                        .accessibilityIdentifier(AX.Tags.detailDescriptionWrite)
                }
            }
            if let message {
                Text(message)
                    .font(DS.Typo.listMeta)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { text = tag.tagDescription ?? "" }
        // Back (iPhone) or another tag (Mac) takes the field away without a focus change. Not after a delete or merge.
        .onDisappear(perform: commit)
        .onChange(of: tag.descriptionData) { _, _ in if !focused { text = tag.tagDescription ?? "" } }
    }

    private func commit() {
        guard !GoneModels.isGone(tag) else { return }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != (tag.tagDescription ?? "") else { return }
        // Clearing one that was never written stays "none" (nothing to sync).
        if typed.isEmpty, stored == nil { return }
        do { try env.store.setTagDescription(id: tag.id, text: typed) } catch { message = TagCopy.describeFailed }
    }

    private func write() {
        guard let jobs = env.summaries else { return }
        focused = false
        message = nil
        let id = tag.id
        Task { @MainActor in
            let outcome = await jobs.describeTagNow(id)
            message = TagCopy.describeOutcome(outcome)
        }
    }
}
