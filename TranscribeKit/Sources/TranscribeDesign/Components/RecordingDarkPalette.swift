import SwiftUI

/// The recording screen's dark colours (redesign of 2026-12-16, `transcript-redesign.md` "Recording"; boards
/// R-iPhone-Recording and R-Mac-Recording): a dark screen with large live text, in both appearances.
///
/// SKELETON (workstream 0.3): starting values; tranche 1.10 sets them from the boards.
public enum RecordingDarkPalette {
    public static let background = Color(hex: 0x0E1116)
    public static let text = Color.white
    public static let secondaryText = Color.white.opacity(0.62)
    /// Live text not yet settled.
    public static let tentativeText = Color.white.opacity(0.45)
    public static let chipFill = Color.white.opacity(0.12)
    public static let record = DS.Colour.record
}
