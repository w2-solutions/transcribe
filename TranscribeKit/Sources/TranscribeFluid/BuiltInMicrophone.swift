#if os(macOS)
import CoreAudio
import Foundation
import TranscribeCore

/// The Mac's built-in microphone, for always-on listening (which uses no other input).
enum BuiltInMicrophone {
    /// One audio device as the choice needs it.
    struct Candidate: Equatable, Sendable {
        var id: AudioDeviceID
        var transportType: UInt32
        var inputStreams: Int
    }

    /// The built-in input device: transport `kAudioDeviceTransportTypeBuiltIn` with at least one input stream,
    /// preferring the default input when it qualifies. Throws `AlwaysOnFailure.noBuiltInMic` when there is none
    /// (a Mac mini, a Mac Studio, a Mac Pro).
    static func find() throws -> AudioDeviceID {
        let candidates = deviceIDs().map {
            Candidate(id: $0, transportType: uint32($0, kAudioDevicePropertyTransportType) ?? 0,
                      inputStreams: inputStreamCount($0))
        }
        guard let id = choose(candidates, defaultInput: defaultInputDevice()) else {
            throw AlwaysOnFailure.noBuiltInMic
        }
        return id
    }

    /// Pure: the qualifying device, the default input first, else the first that qualifies.
    static func choose(_ candidates: [Candidate], defaultInput: AudioDeviceID?) -> AudioDeviceID? {
        let qualifying = candidates.filter { $0.transportType == kAudioDeviceTransportTypeBuiltIn && $0.inputStreams > 0 }
        if let defaultInput, qualifying.contains(where: { $0.id == defaultInput }) { return defaultInput }
        return qualifying.first?.id
    }

    // MARK: HAL

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func deviceIDs() -> [AudioDeviceID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    private static func defaultInputDevice() -> AudioDeviceID? {
        guard let id = uint32(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private static func inputStreamCount(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}

/// `kAudioHardwarePropertySleepingIsAllowed` for this process: 1 lets the Mac idle-sleep while audio IO runs.
/// Always-on sets it to 1 while it captures and puts back the value it read before.
enum SleepingAllowed {
    static func read() -> UInt32? {
        BuiltInMicrophone.uint32(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertySleepingIsAllowed)
    }

    @discardableResult
    static func set(_ value: UInt32) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertySleepingIsAllowed,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var v = value
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                          UInt32(MemoryLayout<UInt32>.size), &v) == noErr
    }
}
#endif
