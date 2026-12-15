import XCTest
@testable import DBVolCore

/// Frames below are real captures from a DX1 II (2026-12-15).
final class Dx1ProtocolTests: XCTestCase {
    private func hex(_ s: String) -> [UInt8] { s.split(separator: " ").map { UInt8($0, radix: 16)! } }

    func testEncodeMatchesVerifiedVolumeWrite() {
        // This exact frame set the headphones from −26 to −27 dB on the device.
        XCTAssertEqual(Dx1.encode(Dx1.write(.hpVolume, 720)), hex("22 33 20 0c 03 81 0a 00 00 02 d0 00 00 66 77 00"))
    }

    func testReadRequest() {
        XCTAssertEqual(Dx1.encode(Dx1.readOutputStateRequest()), hex("22 33 10 01 01 81 0a 00 00 00 00 00 00 66 77 00"))
    }

    func testDecodeAck() {
        let f = Dx1.decode(hex("22 33 21 0c 03 81 0a 00 00 02 d0 18 2b 66 77 00"))
        XCTAssertEqual(f, Dx1.Frame(type: 0x21, total: 12, index: 3, cmd: 0x810a, data: 720))
        XCTAssertNil(Dx1.decode(hex("56 55 02 aa 95 10 00 00 00 00 00 19 08 11 b9 26")))   // meter stream
        XCTAssertNil(Dx1.decode([UInt8](repeating: 0, count: 16)))
    }

    func testRawConversion() {
        XCTAssertEqual(Dx1.rawToDB(780), -21)
        XCTAssertEqual(Dx1.rawToDB(990), 0)
        XCTAssertEqual(Dx1.dbToRaw(-27), 720)
        XCTAssertEqual(Dx1.dbToRaw(-17.4), 820)      // integer dB below −10
        XCTAssertEqual(Dx1.dbToRaw(-5.5), 935)       // half dB above −10
        XCTAssertEqual(Dx1.dbToRaw(-200), 0)
        XCTAssertEqual(Dx1.dbToRaw(3), 990)
    }

    /// The full block the device reported with the headphones at −27 dB.
    private func capturedState() -> Dx1.OutputState {
        var s = Dx1.OutputState()
        let data: [UInt32] = [3842, 130, 720, 670, 670, 990, 0, 0, 0, 0, 0, 0]
        for (i, d) in data.enumerated() {
            s.apply(Dx1.Frame(type: 0x10, total: 12, index: UInt8(i + 1), cmd: 0x810a, data: d))
        }
        return s
    }

    func testStateFromCapture() {
        let s = capturedState()
        XCTAssertEqual(s.outputMask, 2)              // headphones only
        XCTAssertFalse(s.fixed0Db)
        XCTAssertEqual(s.volumeField, .hpVolume)
        XCTAssertEqual(s.volumeRaw, 720)
        XCTAssertEqual(s.volumeDB, -27)
        XCTAssertEqual(s.isMuted, false)
        XCTAssertEqual(s.toggledMuteBits(), 1)
    }

    func testKnobPushUpdatesVolume() {
        var s = capturedState()
        let changed = s.apply(Dx1.decode(hex("22 33 20 0c 03 81 0a 00 00 02 da 00 00 66 77 00"))!)
        XCTAssertEqual(changed, .hpVolume)
        XCTAssertEqual(s.volumeDB, -26)
    }

    func testIgnoresUnrelatedAndImplausibleFrames() {
        var s = capturedState()
        XCTAssertNil(s.apply(Dx1.Frame(type: 0x20, total: 1, index: 1, cmd: 0x111a, data: 1)))    // heartbeat
        XCTAssertNil(s.apply(Dx1.Frame(type: 0x20, total: 12, index: 3, cmd: 0x810a, data: 5000)))
        XCTAssertEqual(s.volumeRaw, 720)
    }

    func testUnknownStateGivesNoVolume() {
        var s = Dx1.OutputState()
        XCTAssertNil(s.volumeRaw)
        s.apply(Dx1.Frame(type: 0x21, total: 12, index: 3, cmd: 0x810a, data: 720))
        XCTAssertNil(s.volumeRaw, "without the state word the controlled output is unknown")
    }

    /// Block the device sends right after being plugged in, while still booting (from the log, 18:49:03).
    func testBootBlockIsRejected() {
        var s = Dx1.OutputState()
        let data: [UInt32] = [3842, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        for (i, d) in data.enumerated() {
            s.apply(Dx1.Frame(type: 0x10, total: 12, index: UInt8(i + 1), cmd: 0x810a, data: d))
        }
        XCTAssertFalse(s.isValid)
        XCTAssertNil(s.volumeField)
        XCTAssertNil(s.volumeRaw)
        XCTAssertNil(s.toggledMuteBits())
        // A later real block makes it valid again.
        let real: [UInt32] = [3842, 130, 750, 670, 670, 990, 0, 0, 0, 0, 0, 0]
        for (i, d) in real.enumerated() {
            s.apply(Dx1.Frame(type: 0x10, total: 12, index: UInt8(i + 1), cmd: 0x810a, data: d))
        }
        XCTAssertTrue(s.isValid)
        XCTAssertEqual(s.volumeDB, -24)
    }

    func testValidationRules() {
        XCTAssertTrue(capturedState().isValid)
        var s = capturedState()
        s.apply(Dx1.Frame(type: 0x10, total: 12, index: 1, cmd: 0x810a, data: 3841))     // protocol version 1
        XCTAssertFalse(s.isValid)
        s = capturedState()
        s.apply(Dx1.Frame(type: 0x10, total: 12, index: 2, cmd: 0x810a, data: 2 | 8))    // fixed 0 dB on headphones
        XCTAssertFalse(s.isValid)
        s = capturedState()
        s.apply(Dx1.Frame(type: 0x10, total: 12, index: 7, cmd: 0x810a, data: 4))        // unknown mute bits
        XCTAssertFalse(s.isValid)
    }

    func testFixedZeroDbOutputHasNoVolume() {
        var s = capturedState()
        s.apply(Dx1.Frame(type: 0x10, total: 12, index: 2, cmd: 0x810a, data: 128 | 8 | 1))   // line out, fixed 0 dB
        XCTAssertTrue(s.isValid)
        XCTAssertNil(s.volumeField)
    }

    func testOutputSelection() {
        var s = capturedState()
        s.apply(Dx1.Frame(type: 0x10, total: 12, index: 2, cmd: 0x810a, data: 1))
        XCTAssertEqual(s.volumeField, .loVolume)
        s.apply(Dx1.Frame(type: 0x10, total: 12, index: 2, cmd: 0x810a, data: 3))
        XCTAssertEqual(s.volumeField, .loHpVolume)
        s.apply(Dx1.Frame(type: 0x10, total: 12, index: 2, cmd: 0x810a, data: 4 | 32))
        XCTAssertEqual(s.volumeField, .optVolume)
    }

    func testStepFromDeviceValueNeverExceedsOneDB() {
        let p = VolumePolicy(step: 1, minDB: -99, maxDB: 0)
        // Every value the device can report: 10-raw grid up to −10 dB, 5-raw grid above.
        let deviceValues = Array(stride(from: 0, through: 890, by: 10)) + Array(stride(from: 895, through: 990, by: 5))
        for raw in deviceValues {
            let db = Dx1.rawToDB(raw)
            for key in [MediaKey.volumeUp, .volumeDown] {
                let target = Dx1.dbToRaw(p.next(from: db, key: key))
                XCTAssertLessThanOrEqual(abs(target - raw), 10, "raw \(raw) \(key)")
                if key == .volumeUp { XCTAssertGreaterThanOrEqual(target, raw) } else { XCTAssertLessThanOrEqual(target, raw) }
            }
        }
    }
}
