import Foundation
import Testing
@testable import TranscribeCore

/// `CaptureDetail.sessionMode` (always-on) is left out of the JSON while nil, so every stored detail keeps its bytes.
@Suite("Capture detail session mode")
struct CaptureDetailSessionModeTests {
    /// Today's encodings, as stored in `Fixtures/V4Library/manifest.json` (`captureDetailJSON`).
    static let builtInJSON = "{\"hardwareModel\":\"iPhone15,4\",\"input\":\"builtInMic\",\"routeChanged\":false}"
    static let usbJSON = "{\"hardwareModel\":\"Mac16,5\",\"input\":\"usbAudio\",\"inputModelUID\":\"usb:1234\","
        + "\"inputName\":\"Desk mic\",\"routeChanged\":false}"

    @Test func aNilSessionModeEncodesExactlyAsBefore() {
        let withoutParameter = CaptureDetail(hardwareModel: "iPhone15,4", input: CaptureDetail.Input.builtInMic)
        let withNil = CaptureDetail(hardwareModel: "iPhone15,4", input: CaptureDetail.Input.builtInMic, sessionMode: nil)
        #expect(withoutParameter.sessionMode == nil)
        #expect(withoutParameter.json() == Self.builtInJSON)
        #expect(withNil.json() == Self.builtInJSON)
        #expect(withNil == withoutParameter)

        let usb = CaptureDetail(hardwareModel: "Mac16,5", input: CaptureDetail.Input.usbAudio, inputName: "Desk mic",
                                inputModelUID: "usb:1234", sessionMode: nil)
        #expect(usb.json() == Self.usbJSON)
    }

    @Test func storedDetailsDecodeWithNoSessionMode() throws {
        let decoded = try #require(CaptureDetail.decode(Self.builtInJSON))
        #expect(decoded.sessionMode == nil)
        #expect(decoded.json() == Self.builtInJSON)
    }

    @Test func aSessionModeRoundTrips() throws {
        #expect(CaptureDetail.SessionMode.measurement == "measurement")
        #expect(CaptureDetail.SessionMode.default == "default")
        let detail = CaptureDetail(hardwareModel: "iPhone15,4", input: CaptureDetail.Input.builtInMic,
                                   sessionMode: CaptureDetail.SessionMode.default)
        #expect(detail.json() == "{\"hardwareModel\":\"iPhone15,4\",\"input\":\"builtInMic\",\"routeChanged\":false,"
            + "\"sessionMode\":\"default\"}")
        let decoded = try #require(CaptureDetail.decode(detail.json()))
        #expect(decoded == detail)
        #expect(decoded.sessionMode == "default")
    }
}
