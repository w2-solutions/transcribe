import Foundation
import TranscribeCore

/// "Summarise again with" (`summaries-ui.md` "Decisions: the Summary section", Liam 2026-12-11): the models a summary
/// can be made again with on this device, for the Summary section's provenance line (a menu) and the transcript's ⋯
/// menu. Pure; the views only draw it.
///
/// Only this device's rows that are ready now are offered, in list order, by the names the model list uses
/// ("Apple's model", "qwen3:14b"), the one that made the summary on screen checked. Nothing is offered while the
/// section offers no Summarise Again (`SummarySectionModel.offersSummariseAgain`: being made, newer, unreadable, too
/// short, no section) or when no row of this device is ready: then the provenance line is plain text and ⋯ has no item.
public struct SummaryModelMenu: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public var row: RowRef
        /// The model as the list names it.
        public var title: String
        /// This row made the summary on screen (its device and model): drawn with a checkmark.
        public var isCurrent: Bool
        public var id: String { row.string }

        public init(row: RowRef, title: String, isCurrent: Bool = false) {
            self.row = row; self.title = title; self.isCurrent = isCurrent
        }
    }

    /// How ⋯ offers it.
    public enum MoreMenu: Equatable, Sendable {
        /// No item.
        case none
        /// One plain "Summarise again" (exactly one ready model: nothing to choose).
        case single
        /// A submenu "Summarise again with" listing `items`.
        case submenu
    }

    /// Empty when nothing is offered.
    public var items: [Item]

    public init(items: [Item] = []) { self.items = items }

    /// The provenance line is a menu titled "Summarise again with" (one ready model or more); otherwise plain text.
    public var showsMenu: Bool { !items.isEmpty }

    public var moreMenu: MoreMenu {
        switch items.count {
        case 0: .none
        case 1: .single
        default: .submenu
        }
    }

    /// - Parameters:
    ///   - rows: this device's rows that are ready now, in list order (`SummaryJobs.readyOwnRows()`); other rows are
    ///     left out here too.
    ///   - status: what the section shows (`SummaryJobs.viewStatus(of:)`); nil (not known yet) offers nothing.
    public static func make(rows: [ListedRow], status: SummaryStatus?) -> SummaryModelMenu {
        let ready = rows.filter { $0.isThisDevice && $0.ref.key.isChoosable && $0.status == .ready }
        guard SummarySectionModel.offersSummariseAgain(status: status, available: !ready.isEmpty) else {
            return SummaryModelMenu()
        }
        var current: RecordingSummary.Provenance?
        if case .ready(let summary, _)? = status { current = summary.by }
        var checked = false
        let items = ready.map { row -> Item in
            let isCurrent = !checked && (current.map { made(row.ref, by: $0) } ?? false)
            if isCurrent { checked = true }
            return Item(row: row.ref, title: row.displayModel, isCurrent: isCurrent)
        }
        return SummaryModelMenu(items: items)
    }

    /// The row made a summary with this provenance: the same device, and its model (Apple's row writes the provider
    /// kind `apple`, or `fake` in fake runs; a model server's row writes its key's model, `SummaryJobs.byModel`).
    public static func made(_ row: RowRef, by: RecordingSummary.Provenance) -> Bool {
        guard row.device == by.device else { return false }
        switch row.key {
        case .apple:
            return by.provider == LanguageProviderKind.apple.rawValue || by.provider == LanguageProviderKind.fake.rawValue
        case .local(_, let model):
            return by.provider == LanguageProviderKind.localServer.rawValue && by.model == model
        case .hosted(_, let model):
            return by.provider == LanguageProviderKind.remoteAPI.rawValue && by.model == model
        case .unknown:
            return false
        }
    }
}
