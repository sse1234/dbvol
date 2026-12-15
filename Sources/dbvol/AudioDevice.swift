import CoreAudio
import Foundation

/// Thin wrapper around the CoreAudio HAL for one output device's hardware volume.
struct AudioDevice {
    let id: AudioObjectID
    let name: String

    /// The current default output device.
    static func defaultOutput() -> AudioDevice? {
        var id = AudioObjectID(0)
        guard get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                  kAudioObjectPropertyScopeGlobal, 0, &id) == noErr, id != 0 else { return nil }
        var cfName: CFString = "" as CFString
        _ = withUnsafeMutablePointer(to: &cfName) { ptr in
            var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
            var size = UInt32(MemoryLayout<CFString>.size)
            return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, ptr)
        }
        return AudioDevice(id: id, name: cfName as String)
    }

    /// Elements that carry the volume: the main element if it has a settable dB volume,
    /// otherwise the individual channels (changed by the same delta, so balance is kept).
    var volumeElements: [UInt32] {
        if isSettable(kAudioDevicePropertyVolumeDecibels, 0) { return [0] }
        return (1...8).map(UInt32.init).filter { isSettable(kAudioDevicePropertyVolumeDecibels, $0) }
    }

    var hasHardwareVolume: Bool { !volumeElements.isEmpty }

    func decibels(_ element: UInt32) -> Double? {
        var v = Float32(0)
        guard Self.get(id, kAudioDevicePropertyVolumeDecibels, kAudioDevicePropertyScopeOutput, element, &v) == noErr
        else { return nil }
        return Double(v)
    }

    func range(_ element: UInt32) -> (Double, Double)? {
        var r = AudioValueRange()
        guard Self.get(id, kAudioDevicePropertyVolumeRangeDecibels, kAudioDevicePropertyScopeOutput, element, &r) == noErr
        else { return nil }
        return (r.mMinimum, r.mMaximum)
    }

    @discardableResult
    func setDecibels(_ db: Double, _ element: UInt32) -> Bool {
        var v = Float32(db)
        return set(id, kAudioDevicePropertyVolumeDecibels, element, &v) == noErr
    }

    var muteElement: UInt32? {
        if isSettable(kAudioDevicePropertyMute, 0) { return 0 }
        return nil
    }

    func isMuted() -> Bool {
        guard let el = muteElement else { return false }
        var v = UInt32(0)
        _ = Self.get(id, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, el, &v)
        return v != 0
    }

    @discardableResult
    func setMuted(_ muted: Bool) -> Bool {
        guard let el = muteElement else { return false }
        var v = UInt32(muted ? 1 : 0)
        return set(id, kAudioDevicePropertyMute, el, &v) == noErr
    }

    // MARK: - HAL helpers

    private func isSettable(_ sel: AudioObjectPropertySelector, _ el: UInt32) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioDevicePropertyScopeOutput, mElement: el)
        guard AudioObjectHasProperty(id, &addr) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &addr, &settable) == noErr && settable.boolValue
    }

    private static func get<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                               _ scope: AudioObjectPropertyScope, _ el: UInt32, _ value: inout T) -> OSStatus {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: el)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0) }
    }

    private func set<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ el: UInt32, _ value: inout T) -> OSStatus {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioDevicePropertyScopeOutput, mElement: el)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectSetPropertyData(obj, &addr, 0, nil, UInt32(MemoryLayout<T>.size), $0)
        }
    }
}
