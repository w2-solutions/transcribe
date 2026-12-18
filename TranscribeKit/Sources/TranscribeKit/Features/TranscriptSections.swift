import Foundation
import TranscribeCore

/// Where a recording's sections sit among its turns (V13, `tag-sections.md`). Pure.
public enum TranscriptSections {
    /// A section's start may sit this much before its first turn's start (times are rounded on the way in).
    public static let tolerance: Double = 0.5

    /// The section that begins at each turn index: a section starts at the first turn starting at or after its
    /// `start` (less `tolerance`); a section before the first turn starts there; one after the last turn, or a second
    /// section on a turn that already has one, is not shown.
    public static func starts(_ sections: RecordingSections, turnStarts: [Double]) -> [Int: RecordingSection] {
        var out: [Int: RecordingSection] = [:]
        guard !turnStarts.isEmpty else { return out }
        for s in sections.sections {
            guard let i = turnStarts.firstIndex(where: { $0 >= s.start - tolerance }), out[i] == nil else { continue }
            out[i] = s
        }
        return out
    }

    /// What a section shows as its title: its own, else "Section at 12:30".
    public static func title(_ s: RecordingSection) -> String {
        s.title.isEmpty ? "Section at " + DisplayFormat.duration(s.start) : s.title
    }
}

public enum SectionCopy {
    public static let startHere = "Start section here"
    public static let startHereMac = "Start Section Here"
    public static let rename = "Rename…"
    public static let tags = "Tags"
    public static let remove = "Remove Section"
    public static let removeAll = "Remove All Sections"
    public static let sections = "Sections"
    public static let renameTitle = "Rename Section"
    public static let nameField = "Section name"
    public static let foundByAI = "Found by AI"
    public static let findSections = "Find Sections"
    public static let findingSections = "Finding sections…"
    public static let tooShort = "Sections are found in recordings of 10 minutes or more."
    public static let noModel = "No model here can read this whole transcript."
    public static let noneFound = "No sections found."
    public static let failed = "Couldn’t find sections. Try again later."
    /// At most two tags per section.
    public static let tagLimit = "A section has at most 2 tags."
}
