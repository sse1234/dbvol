import XCTest
@testable import DBVolCore

final class DecodeTests: XCTestCase {
    private func data1(_ code: Int, _ state: Int, repeat r: Bool = false) -> Int {
        (code << 16) | (state << 8) | (r ? 1 : 0)
    }

    func testVolumeKeys() {
        XCTAssertEqual(decodeMediaKey(subtype: 8, data1: data1(0, 0x0A)), MediaKeyEvent(key: .volumeUp, isDown: true, isRepeat: false))
        XCTAssertEqual(decodeMediaKey(subtype: 8, data1: data1(1, 0x0A, repeat: true)), MediaKeyEvent(key: .volumeDown, isDown: true, isRepeat: true))
        XCTAssertEqual(decodeMediaKey(subtype: 8, data1: data1(7, 0x0B)), MediaKeyEvent(key: .mute, isDown: false, isRepeat: false))
    }

    func testIgnoresOtherKeysAndSubtypes() {
        XCTAssertNil(decodeMediaKey(subtype: 8, data1: data1(16, 0x0A)))   // play/pause
        XCTAssertNil(decodeMediaKey(subtype: 7, data1: data1(0, 0x0A)))
        XCTAssertNil(decodeMediaKey(subtype: 8, data1: data1(0, 0x05)))
    }
}

final class PolicyTests: XCTestCase {
    let p = VolumePolicy(step: 1, minDB: -127, maxDB: 0)

    func testOnGridSteps() {
        XCTAssertEqual(p.next(from: -17, key: .volumeUp), -16)
        XCTAssertEqual(p.next(from: -17, key: .volumeDown), -18)
    }

    func testOffGridSnapsInPressedDirection() {
        XCTAssertEqual(p.next(from: -20.3, key: .volumeUp), -20)
        XCTAssertEqual(p.next(from: -20.3, key: .volumeDown), -21)
    }

    func testNeverAboveMaxOrBelowMin() {
        XCTAssertEqual(p.next(from: 0, key: .volumeUp), 0)
        XCTAssertEqual(p.next(from: -0.4, key: .volumeUp), 0)
        XCTAssertEqual(p.next(from: -127, key: .volumeDown), -127)
        let capped = VolumePolicy(step: 1, minDB: -60, maxDB: -10)
        XCTAssertEqual(capped.next(from: -10, key: .volumeUp), -10)
        XCTAssertEqual(capped.next(from: -60, key: .volumeDown), -60)
    }

    func testValueAboveCapIsNotRaised() {
        let capped = VolumePolicy(step: 1, minDB: -60, maxDB: -10)
        XCTAssertEqual(capped.next(from: -3, key: .volumeUp), -3)
        XCTAssertEqual(capped.next(from: -3, key: .volumeDown), -10)
    }

    func testOneStepNeverMovesMoreThanStep() {
        for i in stride(from: -1270, through: 0, by: 3) {
            let v = Double(i) / 10
            XCTAssertLessThanOrEqual(p.next(from: v, key: .volumeUp) - v, 1 + 1e-9)
            XCTAssertLessThanOrEqual(v - p.next(from: v, key: .volumeDown), 1 + 1e-9)
        }
    }

    func testHalfDBStep() {
        let half = VolumePolicy(step: 0.5)
        XCTAssertEqual(half.next(from: -17, key: .volumeUp), -16.5)
        XCTAssertEqual(half.next(from: -17.2, key: .volumeDown), -17.5)
    }

    func testDeviceRangeClamp() {
        let c = p.clamped(toDeviceRange: -100, 6)
        XCTAssertEqual(c.minDB, -100)
        XCTAssertEqual(c.maxDB, 0)   // user cap wins over a device that could go above 0
    }

    func testMuteKeepsValue() {
        XCTAssertEqual(p.next(from: -17, key: .mute), -17)
    }
}

final class FormatTests: XCTestCase {
    func testFormat() {
        XCTAssertEqual(formatDB(-17), "\u{2212}17 dB")
        XCTAssertEqual(formatDB(-17.5), "\u{2212}17.5 dB")
        XCTAssertEqual(formatDB(0), "0 dB")
        XCTAssertEqual(formatDB(-0.01), "0 dB")
    }
}
