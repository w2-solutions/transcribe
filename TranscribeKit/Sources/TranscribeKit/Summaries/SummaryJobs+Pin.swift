import Foundation
import TranscribeCore

/// "Summarise again with" (`summaries-ui.md` "Decisions: the Summary section", Liam 2026-12-11): what the views offer.
/// The pin itself is `summariseNow(_:with:)`, and the job choice `nextJob` (`SummaryJobs+Loop.swift`).
extension SummaryJobs {
    /// This device's rows that a request by hand can run on now, in list order: choosable, ready in the list, with a
    /// provider (the rows `ModelRanking.firstReadyOwn()` looks through). Rows of other devices are never offered: a
    /// device cannot make another device run a job.
    public func readyOwnRows() -> [ListedRow] {
        _ = revision
        return ranking.effective.rows.filter { row in
            row.isThisDevice && row.ref.key.isChoosable && row.status == .ready
                && providers.provider(for: row.ref.key) != nil
        }
    }

    /// What the provenance line's menu and ⋯ "Summarise again with" offer for a recording whose section shows
    /// `status` (`viewStatus(of:)`).
    public func modelMenu(status: SummaryStatus?) -> SummaryModelMenu {
        SummaryModelMenu.make(rows: readyOwnRows(), status: status)
    }
}
