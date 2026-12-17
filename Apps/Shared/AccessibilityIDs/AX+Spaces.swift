// Spaces' test ids (redesign of 2026-12-16, `spaces.md`): the switcher, Manage Spaces, New Space, a space's page and
// the transcript's space sheet.
extension AX {
    enum Spaces {
        static let switcher = "spaces.switcher"
        static let switcherAll = "spaces.switcher.all"
        /// `slug` is `AX.slug(name)`.
        static func switcherItem(_ slug: String) -> String { "spaces.switcher.item.\(slug)" }
        static let switcherNew = "spaces.switcher.new"
        static let manage = "spaces.manage"
        static func manageRow(_ i: Int) -> String { "spaces.manage.row.\(i)" }
        static func manageRowHandle(_ i: Int) -> String { "spaces.manage.row.\(i).handle" }
        static let manageNew = "spaces.manage.new"
        static let manageNoSpace = "spaces.manage.noSpace"
        static let new = "spaces.new"
        static let newName = "spaces.new.name"
        static let newCreate = "spaces.new.create"
    }

    /// A space's page (`SpaceDetailView`) and the space sheet.
    enum Space {
        static let detail = "space.detail"
        static let people = "space.people"
        static let devices = "space.devices"
        /// The "Let Claude read <space>" switch.
        static let claude = "space.claude"
        static let share = "space.share"
        static let rename = "space.rename"
        static let delete = "space.delete"
        static let deleteConfirm = "space.deleteConfirm"
        static let peoplePicker = "space.peoplePicker"
        static func peoplePickerRow(_ i: Int) -> String { "space.peoplePicker.row.\(i)" }
        static func devicePickerRow(_ i: Int) -> String { "space.devicePicker.row.\(i)" }
        static let sheet = "space.sheet"
        static func sheetItem(_ slug: String) -> String { "space.sheet.item.\(slug)" }
        static let sheetNone = "space.sheet.none"
    }
}
