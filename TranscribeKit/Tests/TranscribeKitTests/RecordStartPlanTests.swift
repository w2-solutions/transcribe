import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Starting a recording on the Mac (redesign §5.5): every origin × source × explained × app in front.
@Suite("Record start plan")
struct RecordStartPlanTests {
    static let sources: [CaptureSources] = [.microphone, .both, .macAudio]

    /// The rule written out once, independently of the implementation's shape.
    static func expected(_ source: CaptureSources, explained: Bool, origin: RecordStartOrigin,
                         active: Bool) -> RecordStartPlan {
        if source == .microphone || explained { return .start(source) }
        if [.shortcut, .menuBarItem, .callPrompt].contains(origin) && !active { return .startMicrophoneFallback }
        return .explainFirst(source)
    }

    @Test(arguments: RecordStartOrigin.allCases)
    func everyOriginSourceExplainedAndActiveCombination(_ origin: RecordStartOrigin) {
        for source in Self.sources {
            for explained in [false, true] {
                for active in [false, true] {
                    #expect(RecordStartPlan.decide(source: source, explained: explained, origin: origin, appIsActive: active)
                            == Self.expected(source, explained: explained, origin: origin, active: active),
                            "\(origin) \(source) explained \(explained) active \(active)")
                }
            }
        }
    }

    @Test func microphoneOrExplainedStarts() {
        for origin in RecordStartOrigin.allCases {
            #expect(RecordStartPlan.decide(source: .microphone, explained: false, origin: origin, appIsActive: false)
                    == .start(.microphone))
            #expect(RecordStartPlan.decide(source: .both, explained: true, origin: origin, appIsActive: false) == .start(.both))
            #expect(RecordStartPlan.decide(source: .macAudio, explained: true, origin: origin, appIsActive: true)
                    == .start(.macAudio))
        }
    }

    @Test func shortcutMenuBarItemOrCallPromptInTheBackgroundFallsBackToTheMicrophone() {
        for origin in [RecordStartOrigin.shortcut, .menuBarItem, .callPrompt] {
            #expect(RecordStartPlan.decide(source: .both, explained: false, origin: origin, appIsActive: false)
                    == .startMicrophoneFallback)
            #expect(RecordStartPlan.decide(source: .macAudio, explained: false, origin: origin, appIsActive: false)
                    == .startMicrophoneFallback)
            // With Transcribe in front, the explainer shows exactly as for ⌘N.
            #expect(RecordStartPlan.decide(source: .both, explained: false, origin: origin, appIsActive: true)
                    == .explainFirst(.both))
        }
    }

    @Test func onlyTheOriginsThatWorkFromAnyAppAreBackground() {
        #expect(RecordStartOrigin.allCases.filter(\.isBackground) == [.shortcut, .menuBarItem, .callPrompt])
    }

    @Test func eachPlanSaysWhatItRecords() {
        #expect(RecordStartPlan.start(.both).sources == .both)
        #expect(RecordStartPlan.explainFirst(.macAudio).sources == .macAudio)
        #expect(RecordStartPlan.startMicrophoneFallback.sources == .microphone)
    }

    @Test func anyOtherOriginExplainsFirst() {
        for origin in [RecordStartOrigin.recordControl, .menuCommand, .launchRoute] {
            for active in [false, true] {
                #expect(RecordStartPlan.decide(source: .both, explained: false, origin: origin, appIsActive: active)
                        == .explainFirst(.both))
            }
        }
    }
}
