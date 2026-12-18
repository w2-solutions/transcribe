import Foundation
import TranscribeCore

// A space's page, New Space, Rename and Delete (redesign of 2026-12-16; board Spaces-How; `spaces.md` "A space's
// page", "New Space"): the rows' values ("Karan, Priya and Mei", "MacBook Pro", "Sam"), the device picker's rows, the
// people and device toggles, the delete confirmation, and every word these screens show (`SpacesCopy`). Pure: the
// views read `@Query` rows and hand their plain values in.
//
// Built in tranche 2.9 (`SpaceDetailModelTests`).

/// What a space's page decides.
public enum SpaceDetailModel {
    // MARK: People

    /// The People row's value: the names sorted ("Karan, Priya and Mei"); four or more "Karan, Priya, Mei and 2
    /// others"; none "No one yet".
    public static func peopleValue(_ names: [String]) -> String {
        let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        switch sorted.count {
        case 0: return SpacesCopy.noOneYet
        case 1: return sorted[0]
        case 2: return "\(sorted[0]) and \(sorted[1])"
        case 3: return "\(sorted[0]), \(sorted[1]) and \(sorted[2])"
        default:
            let more = sorted.count - 3
            return "\(sorted[0]), \(sorted[1]), \(sorted[2]) and \(more) \(more == 1 ? "other" : "others")"
        }
    }

    /// The voices in the space after the picker toggles `id`: `current` is every voice that carries the space now
    /// ("You" included, though the picker never lists it), so a voice the picker does not show keeps its place.
    public static func toggled(_ id: UUID, in current: Set<UUID>) -> Set<UUID> {
        var out = current
        if out.contains(id) { out.remove(id) } else { out.insert(id) }
        return out
    }

    // MARK: Devices

    /// A device of the library (`LibraryDevice`), as the device picker needs it.
    public struct DeviceRow: Equatable, Sendable {
        public var id: UUID
        public var platform: DevicePlatform
        public var createdAt: Date
        public var activeAt: Date
        /// The name its report carries ("MacBook Pro"); nil when it reports none.
        public var reportName: String?

        public init(id: UUID, platform: DevicePlatform, createdAt: Date, activeAt: Date, reportName: String? = nil) {
            self.id = id; self.platform = platform; self.createdAt = createdAt; self.activeAt = activeAt
            self.reportName = reportName
        }
    }

    /// A row of the device picker ("New recordings on").
    public struct DeviceOption: Equatable, Sendable, Identifiable {
        /// The id as the rules store it (`LibraryDevice.id.uuidString`).
        public var id: String
        /// "This iPhone", "MacBook Pro", "Your Mac", "Your other iPhone (2)".
        public var title: String
        /// "Last seen 3 Oct" for a device not seen for 30 days; nil otherwise.
        public var detail: String?
        public var isThisDevice: Bool
        /// Its new recordings file into the space (`SpaceRules.filingDeviceIDs` holds it).
        public var isOn: Bool

        public init(id: String, title: String, detail: String? = nil, isThisDevice: Bool, isOn: Bool) {
            self.id = id; self.title = title; self.detail = detail; self.isThisDevice = isThisDevice; self.isOn = isOn
        }
    }

    /// How long a device may go unseen before its row says when it was last seen (`DeviceHeartbeat.othersWindow`).
    public static let lastSeenAfter: TimeInterval = 30 * 24 * 3600

    /// The device picker's rows: this device first ("This iPhone", "This Mac"; listed even before its own
    /// `LibraryDevice` row exists, when `selfID` is known), then the others in the order they joined, by the name they
    /// report, else "Your Mac" / "Your other iPhone" (`ModelRanking.labels`, so two of the same read "… (2)"). A device
    /// of an unknown kind is left out.
    public static func deviceOptions(rows: [DeviceRow], selfID: UUID?, selfPlatform: DevicePlatform, rules: SpaceRules,
                                     now: Date, locale: Locale = .current,
                                     timeZone: TimeZone = .current) -> [DeviceOption] {
        let snapshots = rows.map {
            DeviceSnapshot(id: $0.id, platform: $0.platform, createdAt: $0.createdAt, activeAt: $0.activeAt,
                           report: $0.reportName.map { DeviceReport(auto: false, name: $0, rows: []) })
        }
        let selfKey = selfID ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        let labels = ModelRanking.labels(devices: snapshots, selfID: selfKey, selfPlatform: selfPlatform)
        var out: [DeviceOption] = []
        if let selfID {
            out.append(DeviceOption(id: selfID.uuidString, title: SpacesCopy.thisDevice(selfPlatform), detail: nil,
                                    isThisDevice: true, isOn: holds(rules, selfID)))
        }
        let others = rows.filter { $0.id != selfID }.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id.uuidString < $1.id.uuidString
        }
        for row in others {
            let label = labels[row.id] ?? row.platform.noun
            let unseen = now.timeIntervalSince(row.activeAt) > lastSeenAfter
            let detail = unseen ? SpacesCopy.lastSeen(DisplayFormat.dayMonth(row.activeAt, locale: locale,
                                                                              timeZone: timeZone)) : nil
            out.append(DeviceOption(id: row.id.uuidString, title: capitalisedFirst(label), detail: detail,
                                    isThisDevice: false, isOn: holds(rules, row.id)))
        }
        return out
    }

    /// The "New recordings on" row's value: the devices that are on, in the picker's order ("MacBook Pro", "This
    /// iPhone and MacBook Pro"), then any listed id that names no device here ("1 other device"); none "No device".
    public static func devicesValue(_ options: [DeviceOption], rules: SpaceRules) -> String {
        var parts = options.filter(\.isOn).map(\.title)
        let known = Set(options.compactMap { UUID(uuidString: $0.id) })
        var unknownIDs = Set<String>()
        for s in rules.filingDeviceIDs where !s.isEmpty {
            if let id = UUID(uuidString: s) {
                if !known.contains(id) { unknownIDs.insert(id.uuidString) }
            } else {
                unknownIDs.insert(s)
            }
        }
        let unknown = unknownIDs.count
        if unknown > 0 { parts.append(unknown == 1 ? "1 other device" : "\(unknown) other devices") }
        guard !parts.isEmpty else { return SpacesCopy.noDevice }
        for i in parts.indices.dropFirst() { parts[i] = lowercasedYour(parts[i]) }
        return joined(parts)
    }

    /// The rules after the picker toggles the device `id` (a `uuidString`): off removes every entry naming that device
    /// (however its case was written), on adds it last. The other rules are kept.
    public static func toggledDevice(_ id: String, in rules: SpaceRules) -> SpaceRules {
        var out = rules
        let target = UUID(uuidString: id)
        let matches: (String) -> Bool = { s in
            if let target, let other = UUID(uuidString: s) { return other == target }
            return s == id
        }
        if rules.filingDeviceIDs.contains(where: matches) {
            out.filingDeviceIDs.removeAll(where: matches)
        } else {
            out.filingDeviceIDs.append(target?.uuidString ?? id)
        }
        return out
    }

    /// Whether the rules list the device `id`.
    public static func holds(_ rules: SpaceRules, _ id: UUID) -> Bool {
        rules.filingDeviceIDs.contains { UUID(uuidString: $0) == id }
    }

    // MARK: Sharing and deleting

    /// "Share all of Work with"'s value: the people the space is shared with, in people order ("Sam", "Sam and Dana",
    /// "Sam, Dana and 1 other"); none "No one".
    public static func shareValue(_ names: [String]) -> String {
        names.isEmpty ? SpacesCopy.noOne : SharingCopy.names(names)
    }

    /// The delete confirmation's message: "Its 42 recordings stay in All, without a space. People stay too." ("Its 1
    /// recording stays…"; none: "It holds no recordings. People stay too."), then, when the space is shared, who stops
    /// seeing what it shared (" Sam stops seeing the recordings shared through this space.").
    public static func deleteMessage(recordings: Int, sharedWith names: [String]) -> String {
        let base: String
        switch recordings {
        case 0: base = "It holds no recordings. People stay too."
        case 1: base = "Its 1 recording stays in All, without a space. People stay too."
        default: base = "Its \(recordings) recordings stay in All, without a space. People stay too."
        }
        guard !names.isEmpty else { return base }
        let verb = names.count == 1 ? "stops" : "stop"
        return base + " \(SharingCopy.names(names)) \(verb) seeing the recordings shared through this space."
    }

    // MARK: Recordings

    /// A recording row's line on the space page and the "No space" page: "Wed 18 Nov · 2:29 pm · 42 min".
    public static func recordingLine(createdAt: Date, duration: TimeInterval, locale: Locale = .current,
                                     timeZone: TimeZone = .current) -> String {
        DisplayFormat.cardDate(createdAt, locale: locale, timeZone: timeZone) + " · " + TimelineRow.duration(duration)
    }

    /// How many recordings the space page lists before "Show all".
    public static let recordingsShown = 5

    // MARK: Helpers

    static func joined(_ parts: [String]) -> String {
        switch parts.count {
        case 0: return ""
        case 1: return parts[0]
        default: return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
        }
    }

    static func capitalisedFirst(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    /// "Your Mac" read inside a list ("This iPhone and your Mac"); any other name unchanged.
    static func lowercasedYour(_ s: String) -> String {
        s.hasPrefix("Your ") ? "y" + s.dropFirst() : s
    }
}

/// The words of Manage Spaces, New Space, Rename and a space's page (`spaces.md`). iPhone wording; the Mac's buttons
/// read the same (they are already in title case).
public enum SpacesCopy {
    // Manage Spaces
    public static let manageTitle = "Spaces"
    public static let newSpaceButton = "New Space…"
    public static let manageSpacesButton = "Manage Spaces…"
    public static let notInASpace = "Not in a space"
    public static let noSpace = "No space"
    public static let manageOrderNotePhone = "Drag to change the order. Recordings shows your spaces in this order; swipe the row of names to reach the rest."
    public static let manageOrderNoteMac = "Drag to change the order. Recordings shows your spaces in this order."
    public static let manageNote = "Open a space to rename it, choose its people and rules, or delete it. Deleting a space deletes no recordings: they stay in All, without a space."
    public static let moveUp = "Move Up"
    public static let moveDown = "Move Down"
    public static let done = "Done"
    /// "Drag to reorder Work" (the row's handle).
    public static func dragToReorder(_ name: String) -> String { "Drag to reorder \(name)" }

    /// The order note for the platform.
    public static func manageOrderNote(_ platform: DevicePlatform) -> String {
        platform == .mac ? manageOrderNoteMac : manageOrderNotePhone
    }

    // New Space and Rename
    public static let newTitle = "New Space"
    public static let renameTitle = "Rename Space"
    public static let namePlaceholder = "Name"
    public static let people = "People"
    public static let peopleOptional = "Optional. New recordings with these people are filed here."
    public static let cancel = "Cancel"
    public static let create = "Create"
    public static let save = "Save"
    public static let couldntSave = "Couldn't save the space. Try again."

    // A space's page
    public static let explainer = "A space is a main category. You name each one and can have as many as you like. A recording is in one space, and tags stay as finer labels inside it."
    public static func whatPutsARecordingIn(_ name: String) -> String { "What puts a recording in \(name)" }
    public static func rulesFor(_ name: String) -> String { "Rules for \(name)" }
    public static let newRecordingsOn = "New recordings on"
    public static func letClaudeRead(_ name: String) -> String { "Let AI apps read \(name)" }
    public static let claudeOnMac = "AI apps read it on your Mac, when Settings → AI apps is on there."
    public static func shareAllOf(_ name: String) -> String { "Share all of \(name) with" }
    public static let footnote = "Voices are recognised in every space, as today. A space only decides where a recording is filed and who can see it."
    public static let renameButton = "Rename Space…"
    public static let deleteButton = "Delete Space…"
    public static func recordingsIn(_ name: String) -> String { "Recordings in \(name)" }
    public static let noRecordingsYet = "No recordings yet."
    public static func showAll(_ n: Int) -> String { "Show all \(n) in Recordings" }
    public static let noSpaceEmpty = "Every recording is in a space."

    // Values
    public static let noOneYet = "No one yet"
    public static let noOne = "No one"
    public static let noDevice = "No device"
    /// "This iPhone", "This Mac".
    public static func thisDevice(_ platform: DevicePlatform) -> String { "This \(platform.noun)" }
    /// "Last seen 3 Oct".
    public static func lastSeen(_ day: String) -> String { "Last seen \(day)" }

    // Pickers
    public static func peopleIn(_ name: String) -> String { "People in \(name)" }
    public static let peopleEmpty = "Name a voice first. People you name show here."
    public static let peopleNote = "A new recording is filed here when the person who spoke most is in this space."
    public static let devicesNote = "When nobody in a recording is in a space, new recordings from these devices are filed here."

    // Delete
    /// "Delete “Work”?"
    public static func deleteTitle(_ name: String) -> String { "Delete “\(name)”?" }
    public static let deleteConfirm = "Delete Space"
}
