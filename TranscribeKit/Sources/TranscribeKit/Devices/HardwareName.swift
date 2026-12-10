import Foundation
#if os(macOS)
import IOKit
#endif

/// The Mac's hardware family name ("MacBook Pro", "Mac mini", "iMac", "Mac Studio"), the label the other devices show
/// for its models (`model-providers.md` D19). It names the kind of Mac, never its owner (the computer name usually
/// holds a person's name). Never logged.
public enum HardwareName {
    /// Reads the IORegistry's `product-name` (`IODeviceTree:/product`, present on Apple silicon Macs) and keeps its
    /// family. nil when it can't be read (an Intel Mac, the sandbox refusing it: UNCONFIRMED), and always on the iPhone
    /// and iPad. Call it off the main actor.
    public static func read() -> String? {
        #if os(macOS)
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(entry) }
        guard let value = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() else { return nil }
        if let data = value as? Data { return family(data) }
        if let text = value as? String { return family(text) }
        return nil
        #else
        return nil
        #endif
    }

    /// The family from the raw property: a C string, cut at its first NUL.
    static func family(_ data: Data) -> String? {
        let bytes = data.prefix { $0 != 0 }
        return String(data: bytes, encoding: .utf8).flatMap(family)
    }

    /// "MacBook Pro (14-inch, 2023)" → "MacBook Pro": cut at the first " (", trimmed, at most 40 characters; nil when
    /// nothing is left.
    static func family(_ text: String) -> String? {
        var name = text
        if let cut = name.range(of: " (") { name = String(name[..<cut.lowerBound]) }
        name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        return name.isEmpty ? nil : name
    }
}
