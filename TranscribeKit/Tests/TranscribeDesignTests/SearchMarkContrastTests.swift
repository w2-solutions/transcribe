import Foundation
import Testing
@testable import TranscribeDesign

/// The search keyword's mark (redesign round 3) on a Mac row: on a selected row, whose own fill is `accentFill`, it is
/// drawn stronger (`accentMarkSelected`) so it stands out at least as much as the usual mark on a plain row, and the
/// matched words (ink, semibold) stay well above 4.5:1 in both modes.
@Suite struct SearchMarkContrastTests {
    typealias P = SpeakerPaletteTests
    typealias O = DS.Colour.Opacity

    @Test(arguments: [false, true])
    func theMarkOnASelectedRowStandsOutAndReads(dark: Bool) {
        let ground: UInt32 = dark ? P.groundDark : P.groundLight
        let accent: UInt32 = dark ? 0x5B82FF : 0x2457F5
        let ink: UInt32 = dark ? 0xF2F4F7 : 0x0E1116
        let fill = dark ? O.accentFillDark : O.accentFillLight
        let strong = dark ? O.markSelectedDark : O.markSelectedLight

        let plainMark = P.over(accent, fill, ground)          // the usual mark on a plain row
        let selectedRow = P.over(accent, fill, ground)        // a selected row's fill
        let selectedMark = P.over(accent, strong, selectedRow)
        // Stronger than the usual mark against its own background.
        #expect(P.contrast(selectedMark, selectedRow) > P.contrast(plainMark, ground) * 1.1)
        // The matched words read on it (text 4.5:1; it is over 8:1).
        #expect(P.contrast(ink, selectedMark) >= 8)
        #expect(P.contrast(ink, plainMark) >= 4.5)
    }
}
