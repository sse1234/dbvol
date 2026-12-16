import Foundation
import IOKit.hid
import DBVolCore

/// Talks to the DX1 II's vendor HID channel: keeps a live copy of the output-state block
/// (from the device's own pushes, acks and read replies) and writes one volume/mute field at a time.
final class Dx1HID {
    enum StepResult {
        case sent(field: Dx1.Field, raw: Int)
        case noDevice, noState, busy, fixedOutput, atLimit(Double)
    }

    private(set) var device: IOHIDDevice?
    private(set) var state = Dx1.OutputState()
    private(set) var lastFrameAt: Date?
    var verbose = false
    /// Called on the main thread when the device confirms one of our writes.
    var onConfirmed: ((Dx1.OutputState) -> Void)?
    /// Called on the main thread when volume, mute or output changed on the device itself (knob, remote).
    var onExternalChange: ((Dx1.OutputState) -> Void)?
    /// Without a TOPPING Home session the DX1 II does not push knob changes, so re-read the block this often.
    static let pollInterval: TimeInterval = 0.4

    private let manager: IOHIDManager
    private var reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private var pending: (field: Dx1.Field, data: UInt32, timeout: DispatchWorkItem)?
    private var syncGeneration = 0

    init() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: Dx1.vendorID,
            kIOHIDProductIDKey: Dx1.productID,
            kIOHIDPrimaryUsagePageKey: Dx1.usagePage,
        ] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, dev in
            Unmanaged<Dx1HID>.fromOpaque(ctx!).takeUnretainedValue().attach(dev)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, dev in
            Unmanaged<Dx1HID>.fromOpaque(ctx!).takeUnretainedValue().detach(dev)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    // MARK: - Connection

    private func attach(_ dev: IOHIDDevice) {
        device = dev
        state = Dx1.OutputState()
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(dev, reportBuffer, 64, { ctx, _, _, _, _, report, len in
            let bytes = Array(UnsafeBufferPointer(start: report, count: len))
            Unmanaged<Dx1HID>.fromOpaque(ctx!).takeUnretainedValue().received(bytes)
        }, ctx)
        log("DX1 II connected over HID – reading output state")
        syncUntilValid()
    }

    /// After plugging in, the device needs a moment before it reports real values: ask every 0.5 s
    /// (for up to 30 s) until a plausible block has arrived.
    private func syncUntilValid(attempt: Int = 0) {
        if attempt == 0 { syncGeneration += 1 }
        let generation = syncGeneration
        guard device != nil, !state.isValid else {
            if state.isValid {
                log("DX1 II state valid: \(state.outputName) \(state.volumeDB.map { formatDB($0) } ?? "?")")
                poll(generation: generation)
            }
            return
        }
        guard attempt < 60 else { log("DX1 II still reports no valid state after 30 s"); return }
        requestSync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, generation == self.syncGeneration else { return }
            self.syncUntilValid(attempt: attempt + 1)
        }
    }

    private func detach(_ dev: IOHIDDevice) {
        guard dev == device else { return }
        device = nil
        state = Dx1.OutputState()
        syncGeneration += 1
        clearPending()
        log("DX1 II disconnected from HID")
    }

    /// Keeps the local copy in step with changes made on the device (the knob sends nothing unprompted).
    private func poll(generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pollInterval) { [weak self] in
            guard let self, generation == self.syncGeneration, self.device != nil else { return }
            if self.pending == nil { self.requestSync() }
            self.poll(generation: generation)
        }
    }

    func requestSync() {
        _ = send(Dx1.readOutputStateRequest())
    }

    // MARK: - Receive

    private func received(_ bytes: [UInt8]) {
        guard let frame = Dx1.decode(bytes) else { return }
        lastFrameAt = Date()
        let wasValid = state.isValid
        let changed = state.apply(frame)
        if verbose, let changed {
            log("DX1 Frame \(changed) = \(frame.data) (type 0x\(String(frame.type, radix: 16)))")
        }
        if let changed, pending == nil, wasValid, state.isValid,
           changed == .state || changed == .mute || changed == state.volumeField {
            log("DX1 II changed on the device: \(state.outputName) \(state.isMuted == true ? "Mute" : state.volumeDB.map { formatDB($0) } ?? "?")")
            onExternalChange?(state)
        }
        if let p = pending, frame.cmd == Dx1.outputStateCmd, frame.index == p.field.rawValue, frame.data == p.data,
           frame.type == Dx1.FrameType.writeAck.rawValue || frame.type == Dx1.FrameType.readNack.rawValue {
            clearPending()
            onConfirmed?(state)
        }
    }

    // MARK: - Send

    private func send(_ frame: Dx1.Frame) -> Bool {
        guard let dev = device else { return false }
        var bytes = Dx1.encode(frame)
        let st = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, &bytes, bytes.count)
        if st != kIOReturnSuccess { log("HID SetReport fehlgeschlagen: 0x\(String(UInt32(bitPattern: st), radix: 16))") }
        return st == kIOReturnSuccess
    }

    private func write(_ field: Dx1.Field, _ data: UInt32) -> Bool {
        guard send(Dx1.write(field, data)) else { return false }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.pending != nil else { return }
            log("No confirmation from the DX1 II for \(field) = \(data) – re-reading state")
            self.clearPending()
            self.requestSync()
        }
        pending = (field, data, timeout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: timeout)
        return true
    }

    private func clearPending() {
        pending?.timeout.cancel()
        pending = nil
    }

    // MARK: - Actions

    /// One volume step from the value the device last reported. Never sends while a write is unconfirmed.
    func step(_ key: MediaKey, policy: VolumePolicy) -> StepResult {
        guard device != nil else { return .noDevice }
        guard pending == nil else { return .busy }
        guard state.isValid else {
            requestSync()
            return .noState
        }
        guard let field = state.volumeField, let raw = state.volumeRaw else { return .fixedOutput }
        let policy = policy.clamped(toDeviceRange: -99, 0)
        let current = Dx1.rawToDB(raw)
        let target = Dx1.dbToRaw(policy.next(from: current, key: key))
        // Hard guarantee independent of the policy maths: at most one 1 dB grid step, in the pressed direction.
        guard target != raw, abs(target - raw) <= 10,
              key == .volumeUp ? target > raw : target < raw else { return .atLimit(current) }
        return write(field, UInt32(target)) ? .sent(field: field, raw: target) : .noDevice
    }

    func toggleMute() -> StepResult {
        guard device != nil else { return .noDevice }
        guard pending == nil else { return .busy }
        guard let bits = state.toggledMuteBits() else {
            requestSync()
            return .noState
        }
        return write(.mute, bits) ? .sent(field: .mute, raw: Int(bits)) : .noDevice
    }
}
