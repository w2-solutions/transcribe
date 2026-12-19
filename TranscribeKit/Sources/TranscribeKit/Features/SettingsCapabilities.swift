import Foundation
import TranscribeCore

// "What Transcribe can do" (glass build of 2026-12-19; boards S-Mac-Overview and M-FirstLaunch): the Mac Overview's
// seven capability rows, and the four "When you want more" rows of the first-launch pane. Each row says what the
// capability is, its state in a few words and the one thing to do about it. Pure, from `SettingsOverview.Input`;
// the views draw them with the kit's `CapabilityRow`.

public enum SettingsCapability: String, Sendable, CaseIterable {
    case record, calls, dictate, alwaysOn, summaries, aiApps, syncShare
}

/// A capability's state dot: green, grey or amber (the design kit's `StatusTone`).
public enum CapabilityTone: Sendable { case on, off, problem }

public struct SettingsCapabilityRow: Equatable, Sendable, Identifiable {
    public var capability: SettingsCapability
    /// "Record a conversation".
    public var title: String
    /// A sentence under the title (the first-launch pane); empty shows none (the Overview's rows).
    public var detail: String
    /// "Ready · Microphone and Mac audio".
    public var state: String
    public var tone: CapabilityTone
    /// The capability's shortcut ("fn Z"), or nil.
    public var keyCap: String?
    /// The row's button: "Record", "Change…", "Turn On Pasting…".
    public var actionTitle: String
    /// The button is the screen's one primary action (Record on the Overview).
    public var isPrimary: Bool
    /// The Settings pane the button opens; nil when it does something else (Record starts a recording; "Allow Mac
    /// Audio…" answers the Mac audio explainer).
    public var pane: MacSettingsPane?
    public var id: SettingsCapability { capability }

    public init(capability: SettingsCapability, title: String, detail: String = "", state: String,
                tone: CapabilityTone, keyCap: String? = nil, actionTitle: String, isPrimary: Bool = false,
                pane: MacSettingsPane? = nil) {
        self.capability = capability; self.title = title; self.detail = detail; self.state = state; self.tone = tone
        self.keyCap = keyCap; self.actionTitle = actionTitle; self.isPrimary = isPrimary; self.pane = pane
    }
}

public enum SettingsCapabilities {
    public static let heading = "What Transcribe can do"
    /// The first-launch pane's heading over its four rows.
    public static let firstLaunchHeading = "When you want more"

    // Button titles.
    public static let recordButton = RecordMenuModel.buttonTitle
    public static let change = "Change…"
    public static let turnOnPasting = "Turn On Pasting…"
    public static let turnOn = "Turn On…"
    public static let chooseModels = "Choose Models"
    public static let setUp = "Set Up…"
    public static let manage = "Manage"
    public static let allowMacAudio = "Allow Mac Audio…"
    public static let tryIt = "Try It"
    public static let learnMore = "Learn More"

    // MARK: The Overview

    /// All seven, in the board's order.
    public static func overview(_ input: SettingsOverview.Input) -> [SettingsCapabilityRow] {
        [record(input), calls(input), dictate(input), alwaysOn(input), summaries(input), aiApps(input),
         syncShare(input)]
    }

    /// "Record a conversation": "Ready · Microphone and Mac audio" with the record key and Record (recording works
    /// while the speech models are still getting ready); "Speech models couldn’t load" (a problem, opens Recording).
    static func record(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        if input.speechModels == .failed {
            return SettingsCapabilityRow(capability: .record, title: "Record a conversation",
                                         state: "Speech models couldn’t load", tone: .problem, keyCap: input.recordKey,
                                         actionTitle: change, pane: .recording)
        }
        return SettingsCapabilityRow(capability: .record, title: "Record a conversation",
                                     state: "Ready · \(RecordingSourceCopy.title(input.recordingSource))", tone: .on,
                                     keyCap: input.recordKey, actionTitle: recordButton, isPrimary: true)
    }

    /// "Record calls": "On · asks when a call starts", or "Off".
    static func calls(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        SettingsCapabilityRow(capability: .calls, title: "Record calls",
                              state: input.askToRecordCalls ? "On · asks when a call starts" : SettingsOverview.off,
                              tone: input.askToRecordCalls ? .on : .off, actionTitle: change, pane: .calls)
    }

    /// "Dictate anywhere": "Off · no shortcut set"; "Pasting needs a one-time permission" (a problem, with Turn On
    /// Pasting…); "Ready".
    static func dictate(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let title = "Dictate anywhere"
        guard let key = input.dictateKey, !key.isEmpty else {
            return SettingsCapabilityRow(capability: .dictate, title: title, state: "Off · no shortcut set", tone: .off,
                                         actionTitle: setUp, pane: .dictation)
        }
        if input.pastingNeedsPermission {
            return SettingsCapabilityRow(capability: .dictate, title: title,
                                         state: "Pasting needs a one-time permission", tone: .problem, keyCap: key,
                                         actionTitle: turnOnPasting, pane: .dictation)
        }
        return SettingsCapabilityRow(capability: .dictate, title: title, state: "Ready", tone: .on, keyCap: key,
                                     actionTitle: change, pane: .dictation)
    }

    /// "Keep the last hour": "Off · Always-on" with Turn On…; while it is on, the Overview's own state ("Listening ·
    /// last 48 min", "Paused · Low Power Mode"); "Not available".
    static func alwaysOn(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let row = SettingsOverview.alwaysOn(input)
        let isOn = row.shortState == SettingsOverview.on
        let state: String
        if isOn {
            state = row.state
        } else if row.state == SettingsOverview.off {
            state = "\(SettingsOverview.off) · \(SettingsOverview.alwaysOnTitle)"
        } else {
            state = row.state
        }
        return SettingsCapabilityRow(capability: .alwaysOn, title: "Keep the last hour", state: state,
                                     tone: row.isProblem ? .problem : isOn ? .on : .off,
                                     actionTitle: isOn ? change : row.state == SettingsOverview.off ? turnOn : learnMore,
                                     pane: .alwaysOn)
    }

    /// "Summaries and chat": "On · Apple’s model on this Mac"; "On · No model ready" (a problem); "Off". Choose
    /// Models opens the Models half of Summaries & Models.
    static func summaries(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let title = "Summaries and chat"
        guard input.autoSummaries else {
            return SettingsCapabilityRow(capability: .summaries, title: title, state: SettingsOverview.off, tone: .off,
                                         actionTitle: chooseModels, pane: .models)
        }
        if let model = input.firstReadyModel, !model.isEmpty, model != SummaryCopy.noModelReady {
            return SettingsCapabilityRow(capability: .summaries, title: title, state: "\(SettingsOverview.on) · \(model)",
                                         tone: .on, actionTitle: chooseModels, pane: .models)
        }
        return SettingsCapabilityRow(capability: .summaries, title: title,
                                     state: "\(SettingsOverview.on) · \(SummaryCopy.noModelReady)", tone: .problem,
                                     actionTitle: chooseModels, pane: .models)
    }

    /// "Let AI apps read transcripts": "Off · Claude and other MCP apps" with Set Up…; on, the where card's own
    /// state ("On · 1 app waiting", "On · Couldn't start" as a problem) with Manage.
    static func aiApps(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let row = SettingsOverview.claude(input)
        let isOff = row.state == SettingsOverview.off
        return SettingsCapabilityRow(capability: .aiApps, title: "Let AI apps read transcripts",
                                     state: isOff ? "\(SettingsOverview.off) · \(SettingsOverview.aiAppsSubtitle)" : row.state,
                                     tone: row.isProblem ? .problem : isOff ? .off : .on,
                                     actionTitle: isOff ? setUp : manage, pane: .claude)
    }

    /// "Sync and share": "Off" with Set Up… (or "Receiving from Sam": an accepted share arrives with sync off); a
    /// sync problem as iCloud's own state ("Not signed in", "On · Paused"); else "iCloud on", with " · sharing with
    /// 2 people" and " · receiving from Sam" when they apply.
    static func syncShare(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let title = "Sync and share"
        let icloud = SettingsOverview.icloud(input)
        let receiving = SettingsOverview.receivingFrom(input.senders)
        if icloud.isProblem {
            return SettingsCapabilityRow(capability: .syncShare, title: title, state: icloud.state, tone: .problem,
                                         actionTitle: manage, pane: .iCloud)
        }
        guard icloud.shortState == SettingsOverview.on else {
            if let receiving {
                return SettingsCapabilityRow(capability: .syncShare, title: title, state: receiving, tone: .on,
                                             actionTitle: manage, pane: .sharing)
            }
            return SettingsCapabilityRow(capability: .syncShare, title: title, state: SettingsOverview.off, tone: .off,
                                         actionTitle: setUp, pane: .iCloud)
        }
        var parts = ["iCloud on"]
        if input.peopleSharedWith > 0 { parts.append("sharing with \(SharingCopy.peopleCount(input.peopleSharedWith))") }
        if let receiving { parts.append(receiving.prefix(1).lowercased() + String(receiving.dropFirst())) }
        return SettingsCapabilityRow(capability: .syncShare, title: title, state: parts.joined(separator: " · "),
                                     tone: .on, actionTitle: manage, pane: .iCloud)
    }

    // MARK: The first-launch pane

    /// "When you want more": Mac audio ("Allow Mac Audio…"), dictation ("Try It"), always-on ("Learn More") and sync,
    /// sharing and AI app access together ("Set Up…").
    public static func firstLaunch(_ input: SettingsOverview.Input) -> [SettingsCapabilityRow] {
        [firstLaunchMacAudio(input), firstLaunchDictate(input), firstLaunchAlwaysOn(input), firstLaunchData(input)]
    }

    /// "Record calls and other apps": "Not allowed yet" with Allow Mac Audio… (which answers the one-time explainer,
    /// decision 2; macOS still asks once at the first recording); "On" once explained; "Off · Microphone only" while
    /// new recordings use the microphone only.
    static func firstLaunchMacAudio(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let title = "Record calls and other apps"
        let detail = "\(RecordingSourceCopy.macAudioLong) is recorded with your microphone. macOS asks once."
        guard input.recordingSource.includesSystemAudio else {
            return SettingsCapabilityRow(capability: .calls, title: title, detail: detail,
                                         state: "\(SettingsOverview.off) · Microphone only", tone: .off,
                                         actionTitle: change, pane: .recording)
        }
        guard input.macAudioExplained else {
            return SettingsCapabilityRow(capability: .calls, title: title, detail: detail, state: "Not allowed yet",
                                         tone: .off, actionTitle: allowMacAudio)
        }
        return SettingsCapabilityRow(capability: .calls, title: title, detail: detail, state: SettingsOverview.on,
                                     tone: .on, actionTitle: change, pane: .recording)
    }

    /// "Dictate in any app": "Ready" with Try It; "Needs a one-time permission" (a problem); "Off" with no shortcut.
    static func firstLaunchDictate(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let title = "Dictate in any app"
        guard let key = input.dictateKey, !key.isEmpty else {
            return SettingsCapabilityRow(capability: .dictate, title: title,
                                         detail: "Set a shortcut, then hold it and talk. The words are typed where your cursor is.",
                                         state: SettingsOverview.off, tone: .off, actionTitle: setUp, pane: .dictation)
        }
        let detail = "Hold \(key) and talk. The words are typed where your cursor is."
        return SettingsCapabilityRow(capability: .dictate, title: title, detail: detail,
                                     state: input.pastingNeedsPermission ? "Needs a one-time permission" : "Ready",
                                     tone: input.pastingNeedsPermission ? .problem : .on, keyCap: key,
                                     actionTitle: tryIt, pane: .dictation)
    }

    /// "Keep the last hour": "On", "Off" or "Not available", with Learn More.
    static func firstLaunchAlwaysOn(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let row = SettingsOverview.alwaysOn(input)
        let isOn = row.shortState == SettingsOverview.on
        return SettingsCapabilityRow(capability: .alwaysOn, title: "Keep the last hour",
                                     detail: "Always-on keeps the last hour on this \(input.platform.noun), so you can save what was just said.",
                                     state: isOn ? SettingsOverview.on : row.state,
                                     tone: row.isProblem ? .problem : isOn ? .on : .off, actionTitle: learnMore,
                                     pane: .alwaysOn)
    }

    /// "Sync, share and AI app access": "On" once iCloud sync or AI app access is on, else "Off"; Set Up… opens iCloud.
    static func firstLaunchData(_ input: SettingsOverview.Input) -> SettingsCapabilityRow {
        let syncOn = SettingsOverview.icloud(input).shortState == SettingsOverview.on
        let aiOn = input.claude != .off
        return SettingsCapabilityRow(capability: .syncShare, title: "Sync, share and AI app access",
                                     detail: "iCloud sync, sharing with people, and read-only access for Claude and other MCP apps.",
                                     state: syncOn || aiOn ? SettingsOverview.on : SettingsOverview.off,
                                     tone: syncOn || aiOn ? .on : .off, actionTitle: setUp, pane: .iCloud)
    }
}
