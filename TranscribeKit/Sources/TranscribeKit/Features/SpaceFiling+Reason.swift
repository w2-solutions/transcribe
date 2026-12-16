import Foundation
import TranscribeCore

// Why a recording is in its space (`spaces.md`, the reason lines): the first line of the transcript's space sheet.
// Computed when shown from what the recording holds now; no reason is stored. `LibraryStore.spaceExplanation(recordingID:)`
// reads the store into these values.
public extension SpaceFiling {
    /// What the reason line says, with the names it needs.
    enum Explanation: Equatable, Sendable {
        /// In no space (or in a space that is not here).
        case notInSpace
        /// The user chose the space.
        case byHand(space: String)
        /// The recognised person who spoke most is in the space.
        case person(space: String, person: String)
        /// The space's rules list the device that made the recording (this one).
        case device(space: String, device: String)
        /// In the space, for no reason this device can tell (filed on another device, or the people changed since).
        case inSpace(space: String)

        /// The line, as the table in `spaces.md`.
        public var line: String {
            switch self {
            case .notInSpace:
                "Not in a space. Choose one to file it."
            case .byHand(let space):
                "You put this in \(space)."
            case .person(let space, let person):
                "Filed in \(space), because \(person) is \(SpaceFiling.article(for: space)) \(space) person."
            case .device(let space, let device):
                "Filed in \(space), because it was recorded on \(device)."
            case .inSpace(let space):
                "In \(space)."
            }
        }
    }

    /// The reason line for `input` as the recording is now (`input.currentSpaceID`). Pure.
    ///
    /// Set by hand → "You put this in Work."; else the person rule picking the current space → the person line (also on
    /// a device that did not make the recording); else the current space's rules listing this device, on the device that
    /// made it → the device line; else "In Work.". `personNames` names the saved voices; `deviceName` is this device's
    /// name ("MacBook Pro", or "this Mac").
    static func explain(_ input: Input, personNames: [UUID: String], deviceName: String) -> Explanation {
        guard let current = input.currentSpaceID, let space = input.spaces.first(where: { $0.id == current }) else {
            return .notInSpace
        }
        if input.spaceSetByHand { return .byHand(space: space.name) }
        if case .file(let id, .person(let profileID))? = personRule(input), id == current,
           let name = personNames[profileID], !name.isEmpty {
            return .person(space: space.name, person: name)
        }
        if input.madeOnThisDevice, !input.deviceID.isEmpty, space.rules.files(deviceID: input.deviceID) {
            return .device(space: space.name, device: deviceName)
        }
        return .inSpace(space: space.name)
    }

    /// "an" before a space name that starts with a vowel letter ("an Office person"), else "a" ("a Work person").
    static func article(for name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespaces).first else { return "a" }
        return ["a", "e", "i", "o", "u"].contains(first.lowercased()) ? "an" : "a"
    }
}
