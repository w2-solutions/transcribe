import XCTest

/// The space options of 2026-12-18 (`spaces.md` "Space options", `spaces-sort.md`): Manage Spaces' "No space" selects
/// No space in Recordings' switcher, and Sort Into Spaces opens on its spaces step, sorts, and reaches the review. Over
/// the `library` seed (three recordings, no space) with the fake engine; a space is made first ("Office": the seed has
/// a tag "Work", and a space cannot take a tag's name).
final class SpaceOptionsTests: FlowTestCase {
    /// Manage Spaces over the library seed, with a space "Office" made through New Space.
    @MainActor private func launchWithOffice() -> XCUIApplication {
        let app = UITestApp.launch(seed: "library", route: "spaces")
        app.waitFor(AX.Spaces.manage, timeout: 30)
        app.waitFor(AX.Spaces.manageNew).press()
        let field = app.waitFor(AX.Spaces.newName)
        field.press()
        field.typeText("Office")
        app.waitFor(AX.Spaces.newCreate).press()
        app.waitForGone(AX.Spaces.new)
        app.waitFor(AX.Spaces.manageRow(0))
        return app
    }

    @MainActor func testNoSpaceShowsTheRecordingsInNoSpaceAtHome() {
        let app = launchWithOffice()
        Wait.value(app.scrollTo(AX.Spaces.manageNoSpace), equals: "3 recordings")
        app.element(AX.Spaces.manageNoSpace).press()
        app.waitFor(AX.Home.screen)
        let noSpace = app.waitFor(AX.Spaces.switcherNoSpace)
        Wait.until(noSpace, "isSelected == true", timeout: 5, "No space is chosen in the switcher")
        app.assertCount(3, of: AX.Home.row)
        XCTAssertTrue(app.element(AX.Spaces.switcherEdit).exists, "Edit sits at the end of the row")
        app.element(AX.Spaces.switcherAll).press()
        Wait.until(noSpace, "isSelected == false", timeout: 5, "All leaves No space")
    }

    @MainActor func testSortIntoSpacesShowsTheSpacesThenReviews() {
        let app = launchWithOffice()
        app.scrollTo(AX.Spaces.manageSort).press()
        app.waitFor(AX.SpaceSort.spacesStep)
        Wait.label(app.waitFor(AX.SpaceSort.spaceRow(0)), equals: "Office")
        app.waitFor(AX.SpaceSort.start).press()
        app.waitFor(AX.SpaceSort.review, timeout: 30)
        app.waitFor(AX.SpaceSort.cancel).press()
        app.waitForGone(AX.SpaceSort.sheet)
        app.waitFor(AX.Spaces.manage)
    }
}
