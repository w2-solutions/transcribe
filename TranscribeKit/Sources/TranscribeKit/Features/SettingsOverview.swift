import Foundation
import TranscribeCore

// Settings' state text (redesign of 2026-12-16, `settings-redesign.md` "State text"; boards S-iPhone-Settings and
// S-Mac-Overview): every row's state on both apps, so the iPhone list, the Mac sidebar and "Where your recordings are"
// never disagree.
//
// SKELETON (workstream 0.3): names and signatures are final; `rows` is a stub that tranche 1.9 fills, with
// `SettingsOverviewTests`.

/// A row of Settings with a state.
public enum SettingsArea: String, Sendable, CaseIterable {
    case device, icloud, sharing, claude, alwaysOn, recording, summaries, general, about, speechModels
}

/// One row: its title, its state ("On · Up to date") and its short form for the Mac sidebar ("On").
public struct SettingsOverviewRow: Equatable, Sendable, Identifiable {
    public var area: SettingsArea
    public var title: String
    public var state: String
    /// The Mac sidebar's suffix; nil shows none.
    public var shortState: String?
    /// The state is a problem (drawn in amber): "On · Needs a decision", "On · Paused", "Not signed in".
    public var isProblem: Bool

    public var id: SettingsArea { area }

    public init(area: SettingsArea, title: String, state: String, shortState: String? = nil, isProblem: Bool = false) {
        self.area = area; self.title = title; self.state = state; self.shortState = shortState
        self.isProblem = isProblem
    }
}

public enum SettingsOverview {
    /// Everything the state text reads, as plain values.
    public struct Input: Equatable, Sendable {
        public var isMac: Bool
        public var appVersion: String
        public var build: String

        public init(isMac: Bool, appVersion: String, build: String = "") {
            self.isMac = isMac; self.appVersion = appVersion; self.build = build
        }
    }

    /// The rows for `input`, in display order. Pure.
    ///
    /// SKELETON: none (tranche 1.9).
    public static func rows(_ input: Input) -> [SettingsOverviewRow] {
        []
    }
}
