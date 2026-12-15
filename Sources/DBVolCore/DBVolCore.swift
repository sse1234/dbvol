import Foundation

/// The three media keys the helper cares about.
public enum MediaKey: Equatable {
    case volumeUp, volumeDown, mute
}

public struct MediaKeyEvent: Equatable {
    public let key: MediaKey
    public let isDown: Bool
    public let isRepeat: Bool

    public init(key: MediaKey, isDown: Bool, isRepeat: Bool) {
        self.key = key
        self.isDown = isDown
        self.isRepeat = isRepeat
    }
}

/// Decodes an `NSEvent` of type `.systemDefined` (raw values, so this stays testable
/// without AppKit). Media keys use subtype 8 (`NX_SUBTYPE_AUX_CONTROL_BUTTONS`);
/// `data1` packs key code (high 16 bits), key state (0x0A down / 0x0B up) and a repeat flag.
public func decodeMediaKey(subtype: Int, data1: Int) -> MediaKeyEvent? {
    guard subtype == 8 else { return nil }
    let keyCode = (data1 & 0xFFFF_0000) >> 16
    let flags = data1 & 0x0000_FFFF
    let state = (flags & 0xFF00) >> 8
    let key: MediaKey
    switch keyCode {
    case 0: key = .volumeUp     // NX_KEYTYPE_SOUND_UP
    case 1: key = .volumeDown   // NX_KEYTYPE_SOUND_DOWN
    case 7: key = .mute         // NX_KEYTYPE_MUTE
    default: return nil
    }
    switch state {
    case 0x0A: return MediaKeyEvent(key: key, isDown: true, isRepeat: flags & 0x1 != 0)
    case 0x0B: return MediaKeyEvent(key: key, isDown: false, isRepeat: false)
    default: return nil
    }
}

/// Step rules: always relative to the device's current value, snapped to the step grid,
/// never above `maxDB` and never below `minDB`.
public struct VolumePolicy: Equatable {
    public var step: Double
    public var minDB: Double
    public var maxDB: Double

    public init(step: Double = 1, minDB: Double = -127, maxDB: Double = 0) {
        precondition(step > 0, "step must be positive")
        precondition(minDB <= maxDB, "minDB must not exceed maxDB")
        self.step = step
        self.minDB = minDB
        self.maxDB = maxDB
    }

    /// Restricts the policy to what the device actually supports.
    public func clamped(toDeviceRange lo: Double, _ hi: Double) -> VolumePolicy {
        let newMax = min(maxDB, hi)
        let newMin = min(max(minDB, lo), newMax)
        return VolumePolicy(step: step, minDB: newMin, maxDB: newMax)
    }

    /// Next value for one key press. Off-grid values move to the nearest grid point in the
    /// pressed direction (−20.3 dB → −20 up / −21 down), so one press never moves more than `step`.
    public func next(from current: Double, key: MediaKey) -> Double {
        let eps = 1e-6
        let target: Double
        switch key {
        case .volumeUp:
            target = (((current + eps) / step).rounded(.down) + 1) * step
        case .volumeDown:
            target = (((current - eps) / step).rounded(.up) - 1) * step
        case .mute:
            return current
        }
        // A value already above the cap (set elsewhere) is never raised further.
        if key == .volumeUp && current >= maxDB { return current }
        return min(max(target, minDB), maxDB)
    }
}

/// Formats a dB value for the on-screen display, e.g. "−17 dB" or "−17.5 dB".
public func formatDB(_ db: Double) -> String {
    let rounded = (db * 10).rounded() / 10
    if rounded == 0 { return "0 dB" }
    let body = rounded == rounded.rounded()
        ? String(format: "%.0f", abs(rounded))
        : String(format: "%.1f", abs(rounded))
    return (rounded < 0 ? "\u{2212}" : "+") + body + " dB"
}
