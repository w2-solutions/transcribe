import Foundation
import TranscribeCore

// Shared copies in Search's results (redesign of 2026-12-16, `home-timeline.md` "Search"): a copy someone shares with
// this account, read from `Sharing.store` where it is (never copied into the library, never used to learn a voice),
// as plain values Search can match: its title, its transcript (transcript and audio levels only), the speaker names
// the sender sent as text, and the sender's name. In no space (decision 4), with no tags and no voices, so only the
// keyword, the When filter and Whose apply to it (`SearchTabQuery.sharedResults`).

/// One shared copy as Search reads it.
public struct SearchSharedCopy: Equatable, Sendable, Identifiable {
    /// The list's item (one per sender and recording, `SharedListModel.items`).
    public var item: SharedItem
    /// The sender's shown name ("Sam", else "Someone").
    public var senderName: String
    /// The transcript as plain text (turns by line breaks, as `TranscriptDocument.plainText`); empty below the
    /// transcript level.
    public var transcriptText: String
    /// What the keyword is matched against: the title, the transcript, the sent speaker names and the sender's name,
    /// by line breaks (case and diacritics are ignored when matching, `SearchFold`).
    public var searchText: String

    public var id: String { item.key }

    /// The row the timeline draws for it.
    public var timelineItem: TimelineItem { .shared(item, senderName: senderName) }

    public init(item: SharedItem, senderName: String, transcriptText: String = "", speakerNames: [String] = []) {
        self.item = item
        self.senderName = senderName
        self.transcriptText = transcriptText
        var parts: [String] = []
        if let title = item.title, !title.isEmpty { parts.append(title) }
        if !transcriptText.isEmpty { parts.append(transcriptText) }
        parts += speakerNames.filter { !$0.isEmpty }
        parts.append(senderName)
        self.searchText = parts.joined(separator: "\n")
    }

    /// The excerpt of the transcript around the keyword's first match, for the result's highlighted preview, or nil
    /// (the match was in the title or a name, or there is no transcript: show the usual preview). A match never runs
    /// across two turns, as Find's.
    public func excerpt(keyword: String) -> KeywordExcerpt? {
        let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !term.contains(where: \.isNewline), !transcriptText.isEmpty else { return nil }
        return KeywordExcerpt.make(in: transcriptText, keyword: term)
    }
}

public extension SearchSharedCopy {
    /// The item with its stored copy's transcript and sent speaker names (read only; `copy` nil gives the title and
    /// sender alone).
    @MainActor init(item: SharedItem, senderName: String, copy: SharedCopy?) {
        let transcript = copy?.transcriptData.flatMap { try? TranscriptDocument.decode($0) }?.plainText ?? ""
        let names: [String] = (copy?.speakers ?? []).compactMap { $0.name }
        self.init(item: item, senderName: senderName, transcriptText: transcript, speakerNames: names)
    }

    /// Every item of the recipient's lists (`SharedListModel.items(_:senders:)`), with its stored copy found by key.
    /// Build it when `Sharing.store` changes, never per keystroke: it decodes each transcript once.
    @MainActor static func make(_ sections: [SharedSection], copies: [SharedCopy]) -> [SearchSharedCopy] {
        let byKey = Dictionary(copies.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return sections.flatMap { section in
            section.items.map { SearchSharedCopy(item: $0, senderName: section.name, copy: byKey[$0.key]) }
        }
    }
}
