import Foundation

/// Topping DX1 II "Next" HID protocol (vendor usage page 0xFF00, 16-byte reports, no report ID),
/// as used by TOPPING Home. Verified against the device on firmware shipped December 2026.
///
/// Frame layout ("shifted frame"):
///   22 33 <type> <total> <index> <cmd hi> <cmd lo> <data u32 BE> <crc hi> <crc lo> 66 77 00
public enum Dx1 {
    public static let vendorID = 0x152a
    public static let productID = 0x8750
    public static let usagePage = 0xFF00

    /// The 12-frame output-state block that carries volumes, output routing and mute.
    public static let outputStateCmd: UInt16 = 0x810a
    public static let outputStateFrames: UInt8 = 12

    public enum FrameType: UInt8 {
        case readNack = 0x10
        case writeNack = 0x20
        case writeAck = 0x21
    }

    /// 1-based frame index inside the output-state block.
    public enum Field: UInt8 {
        case protocolVersion = 1, state, hpVolume, loVolume, loHpVolume, optVolume, mute
    }

    public struct Frame: Equatable {
        public var type: UInt8
        public var total: UInt8
        public var index: UInt8
        public var cmd: UInt16
        public var data: UInt32

        public init(type: UInt8, total: UInt8, index: UInt8, cmd: UInt16, data: UInt32) {
            self.type = type
            self.total = total
            self.index = index
            self.cmd = cmd
            self.data = data
        }
    }

    public static func encode(_ f: Frame) -> [UInt8] {
        [0x22, 0x33, f.type, f.total, f.index,
         UInt8(f.cmd >> 8), UInt8(f.cmd & 0xFF),
         UInt8(f.data >> 24 & 0xFF), UInt8(f.data >> 16 & 0xFF), UInt8(f.data >> 8 & 0xFF), UInt8(f.data & 0xFF),
         0x00, 0x00,          // CRC: TOPPING Home sends none for these commands
         0x66, 0x77, 0x00]
    }

    public static func decode(_ b: [UInt8]) -> Frame? {
        guard b.count >= 15, b[0] == 0x22, b[1] == 0x33, b[13] == 0x66, b[14] == 0x77 else { return nil }
        let cmd = UInt16(b[5]) << 8 | UInt16(b[6])
        let data = UInt32(b[7]) << 24 | UInt32(b[8]) << 16 | UInt32(b[9]) << 8 | UInt32(b[10])
        return Frame(type: b[2], total: b[3], index: b[4], cmd: cmd, data: data)
    }

    /// Request for the whole output-state block (the device answers with 12 read frames).
    public static func readOutputStateRequest() -> Frame {
        Frame(type: FrameType.readNack.rawValue, total: 1, index: 1, cmd: outputStateCmd, data: 0)
    }

    /// Write of a single field in the output-state block.
    public static func write(_ field: Field, _ data: UInt32) -> Frame {
        Frame(type: FrameType.writeNack.rawValue, total: outputStateFrames, index: field.rawValue,
              cmd: outputStateCmd, data: data)
    }

    // MARK: - Volume units: raw 0…990, dB = raw/10 − 99

    public static let rawMax = 990

    public static func rawToDB(_ raw: Int) -> Double { Double(normalizeRaw(raw)) / 10 - 99 }

    /// Same quantisation as TOPPING Home: 1 dB steps up to −10 dB, 0.5 dB steps above.
    public static func dbToRaw(_ db: Double) -> Int {
        guard db.isFinite else { return 0 }
        let b = max(-99, min(0, db))
        let raw = b <= -10 ? (b.rounded() + 99) * 10 : ((2 * b).rounded() / 2 + 99) * 10
        return normalizeRaw(Int(raw.rounded()))
    }

    public static func normalizeRaw(_ raw: Int) -> Int {
        let b = max(0, min(rawMax, raw))
        if b <= 890 { return 10 * Int((Double(b) / 10).rounded()) }
        if b < 895 { return 890 }
        return 895 + 5 * Int((Double(b - 895) / 5).rounded())
    }

    // MARK: - Device state

    public struct OutputState: Equatable {
        public private(set) var frames: [UInt8: UInt32] = [:]

        public init() {}

        /// Feeds one received frame. Returns the field that changed, if any.
        @discardableResult
        public mutating func apply(_ f: Frame) -> Field? {
            guard f.cmd == Dx1.outputStateCmd, f.total == Dx1.outputStateFrames,
                  (1...Dx1.outputStateFrames).contains(f.index),
                  [FrameType.readNack.rawValue, FrameType.writeNack.rawValue, FrameType.writeAck.rawValue].contains(f.type)
            else { return nil }
            if (Field.hpVolume.rawValue...Field.optVolume.rawValue).contains(f.index), f.data > UInt32(Dx1.rawMax) {
                return nil   // implausible volume, ignore
            }
            let old = frames[f.index]
            frames[f.index] = f.data
            return old == f.data ? nil : Field(rawValue: f.index)
        }

        var stateWord: UInt32? { frames[Field.state.rawValue] }

        /// Same plausibility rules TOPPING Home applies before trusting a block. Right after plugging in,
        /// the device answers with an all-zero block (state 0, volumes 0) while it is still booting.
        public var isValid: Bool {
            guard let proto = frames[Field.protocolVersion.rawValue], proto & 0xFF == 2,
                  let st = stateWord, st & ~0xFF == 0, (1...7).contains(st & 7) else { return false }
            if st >> 3 & 1 == 1 && st & 2 != 0 { return false }      // fixed 0 dB never applies to headphones
            if st >> 6 & 3 > 2 { return false }
            for f in [Field.hpVolume, .loVolume, .loHpVolume, .optVolume] {
                guard let v = frames[f.rawValue], v <= UInt32(Dx1.rawMax) else { return false }
            }
            guard let mute = frames[Field.mute.rawValue], mute & ~3 == 0 else { return false }
            return true
        }

        /// Output mask bits: line out 1, headphones 2, optical 4.
        public var outputMask: UInt32? { stateWord.map { $0 & 7 } }
        public var fixed0Db: Bool { (stateWord ?? 0) >> 3 & 1 == 1 }
        public var controlsOptical: Bool { (stateWord ?? 0) >> 5 & 1 == 1 }

        /// The volume field the knob currently controls, or nil if unknown / fixed 0 dB output.
        public var volumeField: Field? {
            guard isValid, let mask = outputMask, !fixed0Db else { return nil }
            if controlsOptical { return mask & 4 != 0 ? .optVolume : nil }
            switch mask & 3 {
            case 3: return .loHpVolume
            case 2: return .hpVolume
            case 1: return .loVolume
            default: return nil
            }
        }

        public var volumeRaw: Int? {
            guard let field = volumeField, let v = frames[field.rawValue], v <= UInt32(Dx1.rawMax) else { return nil }
            return Int(v)
        }

        public var volumeDB: Double? { volumeRaw.map(Dx1.rawToDB) }

        public var muteBits: UInt32? { isValid ? frames[Field.mute.rawValue].map { $0 & 3 } : nil }

        public var isMuted: Bool? {
            guard let bits = muteBits else { return nil }
            return controlsOptical ? bits & 2 != 0 : bits & 1 != 0
        }

        /// Mute word with the bit for the controlled output flipped, the other bit kept.
        public func toggledMuteBits() -> UInt32? {
            guard let bits = muteBits else { return nil }
            return bits ^ (controlsOptical ? 2 : 1)
        }

        /// Human label for the controlled output.
        public var outputName: String {
            switch volumeField {
            case .hpVolume: return "Headphones"
            case .loVolume: return "Line out"
            case .loHpVolume: return "Line out + HP"
            case .optVolume: return "Optical"
            default: return "DX1"
            }
        }
    }
}
