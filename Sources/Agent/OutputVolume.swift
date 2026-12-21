import AudioToolbox
import CoreAudio

enum OutputVolume {
    static func level(_ current: Float32, raising: Bool) -> Float32 {
        min(1, max(0, current + (raising ? 1 : -1) / 16))
    }

    static func apply(_ change: String) throws -> String {
        var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &output, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { throw Issue("No audio output device") }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                 mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        switch change {
        case "volume_up", "volume_down":
            var value: Float32 = 0
            size = UInt32(MemoryLayout<Float32>.size)
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { throw Issue("Output has no volume control") }
            value = level(value, raising: change == "volume_up")
            guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr else { throw Issue("Could not adjust output volume") }
            return "set output volume to \(Int((value * 100).rounded()))%"
        case "mute", "unmute":
            address.mSelector = kAudioDevicePropertyMute
            var mute: UInt32 = change == "mute" ? 1 : 0
            size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &mute) == noErr else { throw Issue("Output has no mute control") }
            return mute == 1 ? "muted output" : "unmuted output"
        default: throw Issue("Unknown volume change")
        }
    }
}
