import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// People on the Mac (redesign of 2026-12-16; board P-Mac-People; `people.md`): the shared `PeopleView` beside a
/// person's page, in `MacHomeView`'s detail.
///
/// SKELETON (workstream 0.3; tranche 2.13 owns it): the shared list alone.
struct MacPeopleView: View {
    var body: some View {
        // A container of its own, so this id does not replace `PeopleView`'s `AX.People.screen`.
        VStack(spacing: 0) { PeopleView() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.People.macScreen)
    }
}
