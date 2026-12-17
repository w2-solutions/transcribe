import Foundation
import Testing
@testable import TranscribeKit

/// How the Summary card opens and colours its owners (`SummaryCardLayout`, `SummaryOwnerColours`;
/// `transcript-redesign.md` "Header").
@Suite struct SummaryCardLayoutTests {
    /// Collapsed on the iPhone always; on the Mac expanded from a wide card, under the new home only.
    @Test func startsExpanded() {
        #expect(SummaryCardLayout.startsExpanded(isMac: true, newHome: true, cardWidth: 600))
        #expect(SummaryCardLayout.startsExpanded(isMac: true, newHome: true, cardWidth: 900))
        #expect(!SummaryCardLayout.startsExpanded(isMac: true, newHome: true, cardWidth: 599))
        #expect(!SummaryCardLayout.startsExpanded(isMac: true, newHome: false, cardWidth: 900))
        #expect(!SummaryCardLayout.startsExpanded(isMac: false, newHome: true, cardWidth: 900))
        #expect(!SummaryCardLayout.startsExpanded(isMac: false, newHome: false, cardWidth: 900))
        #expect(!SummaryCardLayout.startsExpanded(isMac: true, newHome: true, cardWidth: 0))
    }

    /// Owners match a named speaker by name, ignoring case and spaces; the first of two with one name wins.
    @Test func ownerColours() {
        let table = SummaryOwnerColours.table([("Karan", 0), ("Liam", 1), (" liam ", 4), ("", 2)])
        #expect(SummaryOwnerColours.slot(owner: "Karan", in: table) == 0)
        #expect(SummaryOwnerColours.slot(owner: "karan ", in: table) == 0)
        #expect(SummaryOwnerColours.slot(owner: "LIAM", in: table) == 1)
        #expect(SummaryOwnerColours.slot(owner: "Sam", in: table) == nil)
        #expect(SummaryOwnerColours.slot(owner: "", in: table) == nil)
        #expect(SummaryOwnerColours.slot(owner: "  ", in: table) == nil)
        #expect(table.count == 2)
        #expect(SummaryOwnerColours.table([]).isEmpty)
    }
}
