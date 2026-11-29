import Foundation

/// The always-on folder as files: what is there, launch repair, and deletes. There is no index file: the names and
/// sizes are the index.
public enum BufferIndex {
    /// A segment with less audio than this (0.1 s) is dropped by `repairAll`.
    public static let minRepairFrames = 1_600
    /// Files with names this build does not know are deleted once their modification date is this old.
    public static let unknownMaxAge: TimeInterval = 3600

    /// The segments in `dir`, sorted, and the regular files whose names are not segment names. Folders are ignored.
    /// A missing folder gives empty results.
    public static func scan(_ dir: URL) -> (segments: [BufferSegment], unknown: [URL]) {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys)
        else { return ([], []) }
        var segments: [BufferSegment] = []
        var unknown: [URL] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            if let s = BufferSegment(name: url.lastPathComponent, fileSize: values?.fileSize ?? 0) {
                segments.append(s)
            } else {
                unknown.append(url)
            }
        }
        return (segments.sorted(), unknown.sorted { $0.lastPathComponent < $1.lastPathComponent })
    }

    /// Launch repair: patches every segment's header from its length (`WAVRepair.repairHeader`), and deletes a
    /// segment that cannot be repaired or holds under 0.1 s. Returns the names deleted. Run it only while nothing
    /// writes to the folder.
    @discardableResult public static func repairAll(_ dir: URL) -> [String] {
        var deleted: [String] = []
        for s in scan(dir).segments {
            let url = dir.appendingPathComponent(s.name)
            let keep: Bool
            if let seconds = try? WAVRepair.repairHeader(at: url) {
                keep = Int((seconds * Double(AlwaysOnBuffer.sampleRate)).rounded()) >= minRepairFrames
            } else {
                keep = false
            }
            if !keep {
                try? FileManager.default.removeItem(at: url)
                deleted.append(s.name)
            }
        }
        return deleted
    }

    /// Deletes files with unknown names (a newer format, junk) whose modification date is more than `olderThan`
    /// before `now`. Returns the names deleted.
    @discardableResult public static func deleteUnknown(_ dir: URL, olderThan: TimeInterval = unknownMaxAge,
                                                        now: Date) -> [String] {
        var deleted: [String] = []
        for url in scan(dir).unknown {
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(modified) > olderThan else { continue }
            if (try? FileManager.default.removeItem(at: url)) != nil { deleted.append(url.lastPathComponent) }
        }
        return deleted
    }

    /// Deletes the named segments from `dir`. Names that are not segment names are ignored, so nothing outside the
    /// buffer's own files can be removed; a file that is already gone is not an error.
    public static func delete(names: [String], in dir: URL) {
        for name in names where SegmentName.parse(name) != nil {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }
}
