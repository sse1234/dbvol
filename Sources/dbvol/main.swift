import AppKit
import ApplicationServices
import DBVolCore

// MARK: - Options

struct Options {
    var deviceMatch = "DX1 II"   // substring of the output device name; "*" = any device with hardware volume
    var policy = VolumePolicy(step: 1, minDB: -127, maxDB: 0)
    var hud = true
    var verbose = false
    var command = "run"
}

func usage() -> Never {
    print("""
    dbvol – macOS-Lautstärketasten in festen dB-Schritten auf ein USB-Audiogerät mit Hardware-Volume

    Benutzung: dbvol [run|status] [Optionen]
      run            Tasten abfangen (Standard)
      status         Nur lesen: aktives Ausgabegerät und dB-Werte anzeigen
    Optionen:
      --device NAME  Teil des Gerätenamens (Standard: "DX1 II"), "*" = jedes Gerät mit Hardware-Volume
      --step DB      Schrittweite in dB (Standard: 1)
      --max-db DB    Obergrenze (Standard: 0)
      --min-db DB    Untergrenze (Standard: -127)
      --no-hud       Keine Bildschirmanzeige
      --verbose      Jeden Tastendruck loggen
    """)
    exit(2)
}

func parseOptions() -> Options {
    var o = Options()
    var step = 1.0, minDB = -127.0, maxDB = 0.0
    var args = Array(CommandLine.arguments.dropFirst())
    if let first = args.first, !first.hasPrefix("-") { o.command = first; args.removeFirst() }
    var i = 0
    func value() -> String { i += 1; guard i < args.count else { usage() }; return args[i] }
    func number() -> Double { guard let d = Double(value()) else { usage() }; return d }
    while i < args.count {
        switch args[i] {
        case "--device": o.deviceMatch = value()
        case "--step": step = number()
        case "--max-db": maxDB = number()
        case "--min-db": minDB = number()
        case "--no-hud": o.hud = false
        case "--verbose": o.verbose = true
        default: usage()
        }
        i += 1
    }
    guard step > 0, minDB <= maxDB, ["run", "status"].contains(o.command) else { usage() }
    o.policy = VolumePolicy(step: step, minDB: minDB, maxDB: maxDB)
    return o
}

func log(_ msg: String) {
    FileHandle.standardError.write((ISO8601DateFormatter().string(from: Date()) + " " + msg + "\n").data(using: .utf8)!)
}

// MARK: - Volume control

final class Controller {
    let options: Options
    let hud: HUD?

    init(options: Options) {
        self.options = options
        self.hud = options.hud ? HUD() : nil
    }

    /// The default output device, if it is the one we manage.
    func targetDevice() -> AudioDevice? {
        guard let dev = AudioDevice.defaultOutput(), dev.hasHardwareVolume else { return nil }
        if options.deviceMatch == "*" || dev.name.localizedCaseInsensitiveContains(options.deviceMatch) { return dev }
        return nil
    }

    /// Returns true when the key was handled (and must be swallowed).
    func handle(_ ev: MediaKeyEvent) -> Bool {
        guard let dev = targetDevice() else { return false }
        guard ev.isDown else { return true }   // swallow key-up of keys we own

        switch ev.key {
        case .mute:
            let muted = !dev.isMuted()
            dev.setMuted(muted)
            show(dev, muted: muted)
        case .volumeUp, .volumeDown:
            let els = dev.volumeElements
            guard let ref = els.first, let current = dev.decibels(ref) else { return false }
            var policy = options.policy
            if let (lo, hi) = dev.range(ref) { policy = policy.clamped(toDeviceRange: lo, hi) }
            let target = policy.next(from: current, key: ev.key)
            let delta = target - current
            if delta != 0 {
                for el in els {
                    guard let v = dev.decibels(el) else { continue }
                    let new = el == ref ? target : min(max(v + delta, policy.minDB), policy.maxDB)
                    dev.setDecibels(new, el)
                }
            }
            if dev.isMuted() { dev.setMuted(false) }
            let readBack = dev.decibels(ref) ?? target
            if abs(readBack - target) > 0.05 {
                log("Warnung: \(dev.name) meldet \(readBack) dB statt \(target) dB")
            }
            if options.verbose { log("\(ev.key) \(dev.name): \(current) -> \(readBack) dB") }
            show(dev, muted: false)
        }
        return true
    }

    func show(_ dev: AudioDevice, muted: Bool) {
        guard let hud else { return }
        if muted { hud.show("Mute"); return }
        if let ref = dev.volumeElements.first, let db = dev.decibels(ref) { hud.show(formatDB(db)) }
    }
}

// MARK: - Event tap

var controller: Controller!
var eventTap: CFMachPort?

let tapCallback: CGEventTapCallBack = { _, type, cgEvent, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(cgEvent)
    }
    guard type.rawValue == UInt32(NX_SYSDEFINED),
          let ns = NSEvent(cgEvent: cgEvent),
          let ev = decodeMediaKey(subtype: Int(ns.subtype.rawValue), data1: ns.data1)
    else { return Unmanaged.passUnretained(cgEvent) }
    return controller.handle(ev) ? nil : Unmanaged.passUnretained(cgEvent)
}

func installTap() -> Bool {
    let mask = CGEventMask(1 << UInt64(NX_SYSDEFINED))
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                      options: .defaultTap, eventsOfInterest: mask,
                                      callback: tapCallback, userInfo: nil) else { return false }
    eventTap = tap
    let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
}

// MARK: - Main

let options = parseOptions()

if options.command == "status" {
    guard let dev = AudioDevice.defaultOutput() else { print("Kein Ausgabegerät"); exit(1) }
    let matches = options.deviceMatch == "*" || dev.name.localizedCaseInsensitiveContains(options.deviceMatch)
    print("Ausgabegerät: \(dev.name) (id \(dev.id)) – \(matches ? "wird gesteuert" : "passt nicht zu \"\(options.deviceMatch)\"")")
    print("Hardware-Volume-Elemente: \(dev.volumeElements)")
    for el in dev.volumeElements {
        let r = dev.range(el).map { "\($0.0)…\($0.1)" } ?? "?"
        print("  el\(el): \(dev.decibels(el).map { formatDB($0) } ?? "?")  (Bereich \(r) dB)")
    }
    print("Mute: \(dev.isMuted())")
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
controller = Controller(options: options)

let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
if !trusted { log("Warte auf Bedienungshilfen-Freigabe (Systemeinstellungen › Datenschutz & Sicherheit › Bedienungshilfen) …") }

func startWhenAllowed() {
    if installTap() {
        log("dbvol läuft: \(options.policy.step) dB-Schritte, \(options.policy.minDB)…\(options.policy.maxDB) dB, Gerät \"\(options.deviceMatch)\"")
    } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { startWhenAllowed() }
    }
}
startWhenAllowed()
app.run()
