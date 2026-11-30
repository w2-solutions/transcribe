import Foundation
import Testing
@testable import TranscribeCore

/// The `AVAudioSession` error codes always-on maps when a start or resume fails (iOS 27 SDK,
/// CoreAudioTypes `AudioSessionTypes.h`), and the four-character rendering used in logs.
@Suite("Audio session error table")
struct AudioSessionErrorTableTests {
    @Test func theConstantsAreTheHeadersFourCharacterCodes() {
        #expect(AudioSessionErrorTable.cannotInterruptOthers == 560_557_684)
        #expect(AudioSessionErrorTable.cannotStartRecording == 561_145_187)
        #expect(AudioSessionErrorTable.insufficientPriority == 561_017_449)
        #expect(AudioSessionErrorTable.siriIsRecording == 1_936_290_409)
        #expect(AudioSessionErrorTable.fourCC(AudioSessionErrorTable.cannotInterruptOthers) == "!int")
        #expect(AudioSessionErrorTable.fourCC(AudioSessionErrorTable.cannotStartRecording) == "!rec")
        #expect(AudioSessionErrorTable.fourCC(AudioSessionErrorTable.insufficientPriority) == "!pri")
        #expect(AudioSessionErrorTable.fourCC(AudioSessionErrorTable.siriIsRecording) == "siri")
    }

    @Test func backgroundRefusalsNeedTheFront() {
        #expect(AudioSessionErrorTable.failure(forCode: 0x21696E74) == .needsForeground)   // '!int'
        #expect(AudioSessionErrorTable.failure(forCode: 0x21726563) == .needsForeground)   // '!rec'
    }

    @Test func aCallOrSiriIsACallInProgress() {
        #expect(AudioSessionErrorTable.failure(forCode: 0x21707269) == .callInProgress)    // '!pri'
        #expect(AudioSessionErrorTable.failure(forCode: 0x73697269) == .callInProgress)    // 'siri'
    }

    @Test func anyOtherCodeIsOtherWithItsFourCCOrNumber() {
        #expect(AudioSessionErrorTable.failure(forCode: 0x21616374) == .other("OSStatus !act"))   // IsBusy
        #expect(AudioSessionErrorTable.failure(forCode: 0x6D737276) == .other("OSStatus msrv"))   // MediaServicesFailed
        #expect(AudioSessionErrorTable.failure(forCode: -50) == .other("OSStatus -50"))           // BadParam
        #expect(AudioSessionErrorTable.failure(forCode: 0) == .other("OSStatus 0"))
        #expect(AudioSessionErrorTable.failure(forCode: 12_345) == .other("OSStatus 12345"))
    }

    @Test func fourCCFallsBackToTheNumber() {
        #expect(AudioSessionErrorTable.fourCC(0x21696E74) == "!int")
        #expect(AudioSessionErrorTable.fourCC(-50) == "-50")
        #expect(AudioSessionErrorTable.fourCC(0x0000_0001) == "1")                  // unprintable bytes
        #expect(AudioSessionErrorTable.fourCC(0x8000_0000) == "2147483648")         // high byte not ASCII
        #expect(AudioSessionErrorTable.fourCC(0x1_0000_0000) == "4294967296")       // wider than 32 bits
    }
}
