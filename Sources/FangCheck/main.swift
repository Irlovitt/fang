import Foundation
import FangCore

// Checks the parts of the app that don't need a Mac or a mouse. Run with: swift run FangCheck
var failures = 0, passed = 0
func check(_ what: String, _ ok: @autoclosure () throws -> Bool) {
    do { if try ok() { passed += 1; return } } catch { print("  threw \(error)") }
    failures += 1
    print("FAILED: \(what)")
}
func throwsError(_ e: MouseError, _ body: () throws -> Void) -> Bool {
    do { try body(); return false } catch { return error as? MouseError == e }
}

let v2 = Product.find(0xA6)!, v3 = Product.find(0xC1)!, v3cable = Product.find(0xC0)!

// Wire format, against captures published for the same protocol
let fw = Command.firmware.bytes
check("report is 90 bytes", fw.count == 90)
check("firmware request", fw[1] == 0x1F && fw[5] == 2 && fw[7] == 0x81 && fw[88] == 0x83)
check("report round trip", Report(bytes: fw) == Command.firmware)
check("short report refused", Report(bytes: [1, 2, 3]) == nil)
let defaultStages: [UInt8] = [1, 4, 5, 1, 1, 0x90, 1, 0x90, 0, 0, 2, 3, 0x20, 3, 0x20, 0, 0, 3, 6, 0x40, 6, 0x40, 0, 0,
                              4, 0x0C, 0x80, 0x0C, 0x80, 0, 0, 5, 0x19, 0, 0x19, 0, 0, 0]
check("DPI stages match a real capture",
      Array(Command.setStages([400, 800, 1600, 3200, 6400].map { DPI($0) }, active: 3).arguments.prefix(38)) == defaultStages)
let back = Trigger(.viperV2Pro, Slot(.back, .standard))
check("button matches a real capture",
      Array(Command.setButton(.back, .standard, payload: ButtonAction.mouse(.back).payload(for: back)).arguments.prefix(10)) == [1, 4, 0, 1, 1, 4, 0, 0, 0, 0])
check("volume up matches a real capture", ButtonAction.media(0xE9).payload(for: back) == [0x0A, 2, 0, 0xE9, 0, 0, 0])
check("8000 Hz code", Command.setPollingExtended(8000, slot: 1)?.arguments.prefix(2) == [1, 1])
check("impossible rate refused", Command.setPolling(8000) == nil)

// Every action survives a trip through the mouse
let actions: [ButtonAction] = [.disabled, .mouse(.left), .mouse(.scrollDown), .doubleClick, .turbo(.left, intervalMs: 100),
    .key([.command, .shift], usage: 0x22), .media(0xCD), .hypershift, .dpi(.up), .dpi(.down), .dpi(.cycleUp), .dpi(.cycleDown),
    .dpi(.stage(3)), .dpi(.clutch(DPI(400, 35_000))), .raw([0x07, 1, 4, 0, 0, 0, 0])]
for a in actions {
    check("\(a) round trip", ButtonAction(payload: a.payload(for: back)) == a)
    check("\(a) as JSON", try JSONDecoder().decode(ButtonAction.self, from: JSONEncoder().encode(a)) == a)
}
check("truncated payload is kept raw", ButtonAction(payload: [1]) == .raw([1]))

// App triggers never collide
check("triggers are unique", Set(Trigger.all.map { "\($0.usage)-\($0.modifiers.rawValue)" }).count == 32)
check("trigger key codes agree", Trigger.all.allSatisfy { Keys.mac($0.macKeyCode)?.usage == $0.usage })
check("key table: A, 1, Return", Keys.mac(0)?.usage == 4 && Keys.mac(0x12)?.name == "1" && Keys.usage(0x28)?.name == "Return")

// Reading
for p in Product.all {
    let sim = SimulatedMouse(product: p)
    let s = MouseSession(product: p, transport: sim, pace: 0)
    check("\(p.pid): reads everything", try {
        let r = try s.readSettings()
        return r.stages.count == 5 && r.activeStage == 2 && r.pollingHz == 1000 && r.sleepSeconds == 300 && r.lowPowerPercent == 15
            && r.tracking == Tracking(level: .medium) && (r.rotation != nil) == (p.family == .viperV3Pro) && (r.dynamic != nil) == (p.family == .viperV3Pro) && r.buttons.count == 16 && (r.dongleLight != nil) == p.dongleLight
    }())
    check("\(p.pid): battery", try s.power() == Power(percent: 78, charging: false))
    check("\(p.pid): serial", try s.serial().hasPrefix("DEMO"))
}

// Writing everything, then nothing
do {
    let sim = SimulatedMouse(product: v3)
    let s = MouseSession(product: v3, transport: sim, pace: 0)
    let before = try s.readSettings()
    check("no change, no writes", try { let r = try s.apply(before, over: before); return r.issues.isEmpty && sim.writes.isEmpty }())
    var w = before
    w.stages = [DPI(801), DPI(1600, 1200)]; w.activeStage = 1
    w.pollingHz = 8000; w.sleepSeconds = 900; w.lowPowerPercent = 30; w.dongleLight = 3
    w.tracking = Tracking(asymmetric: true, level: .high, lift: 20, landing: 5)
    w.rotation = -15; w.dynamic = DynamicSensitivity(on: true, mode: .custom, multipliers: [1, 1, 1.2, 1.4, 1.5])
    w[Slot(.back, .standard)] = .app(.macro(UUID()))
    w[Slot(.forward, .standard)] = .hypershift
    w[Slot(.right, .hypershift)] = .key(.command, usage: 6)
    let r = try s.apply(w, over: before)
    check("all changes accepted", r.issues.isEmpty)
    let after = try s.readSettings()
    check("mouse holds DPI", after.stages == w.stages && after.activeStage == 1)
    check("current DPI follows the active stage", try s.dpi() == DPI(1600, 1200))
    check("mouse holds the rest", after.pollingHz == 8000 && after.sleepSeconds == 900 && after.lowPowerPercent == 30
        && after.dongleLight == 3 && after.rotation == -15 && after.tracking?.asymmetric == true && after.dynamic?.mode == .custom)
    check("levels use the bytes Synapse uses", sim.registers[0x0B05]?.prefix(4) == [0, 4, 19, 4] && sim.registers[0x0B0B] == [0, 4, 4, 0])
    check("the whole curve arrives", sim.curve.suffix(4) == [0, 0, 0xC0, 0x3F] && sim.curve.prefix(4) == [0, 0, 0x80, 0x3F])
    check("HyperShift written on both layers", after[Slot(.forward, .standard)] == .hypershift && after[Slot(.forward, .hypershift)] == .hypershift)
    check("app action arrives as its trigger key", after[Slot(.back, .standard)] == .key([.control, .option, .command], usage: 0x6B))
    let n = sim.writes.count
    check("second apply writes nothing", try s.apply(w, over: r.settings).issues.isEmpty && sim.writes.count == n)
    check("restore puts the original back", try { _ = try s.apply(before, over: r.settings); 
        var back = try s.readSettings()
        guard back.dynamic?.on == false else { return false }
        back.dynamic = before.dynamic   // the mode left behind has no effect while it's off
        return back == before }())
} catch { check("V3 write run: \(error)", false) }

// Differences between the mice
check("V2 rounds DPI to 50", Family.viperV2Pro.clampDPI(823) == 800 && Family.viperV2Pro.clampDPI(99_999) == 30_000)
check("V3 keeps single steps", Family.viperV3Pro.clampDPI(823) == 823 && Family.viperV3Pro.clampDPI(1) == 100)
check("cable falls back to 1000 Hz silently", try {
    let s = MouseSession(product: v3cable, transport: SimulatedMouse(product: v3cable), pace: 0)
    let now = try s.readSettings(); var w = now; w.pollingHz = 8000
    let r = try s.apply(w, over: now)
    return r.issues.isEmpty && r.settings.pollingHz == 1000
}())

// Trouble
func fresh(_ p: Product = v2) -> (SimulatedMouse, MouseSession) {
    let sim = SimulatedMouse(product: p); return (sim, MouseSession(product: p, transport: sim, pace: 0))
}
do { let (sim, s) = fresh(); sim.asleep = true; check("sleeping mouse", throwsError(.asleep) { _ = try s.readSettings() }) }
do { let (sim, s) = fresh(); sim.busyAnswers = 3; check("busy receiver is waited for", try s.power().percent == 78) }
do {
    let (sim, s) = fresh(); sim.unsupportedClasses = [0x0B]
    check("missing feature is left out", try { let r = try s.readSettings(); return r.tracking == nil && r.pollingHz == 1000 }())
}
do {
    let (sim, s) = fresh(); let now = try s.readSettings()
    sim.ignoresWritesTo = [0x020C, 0x0703]
    var w = now; w[Slot(.back, .standard)] = .disabled; w.sleepSeconds = 600
    let r = try s.apply(w, over: now)
    check("ignored writes are reported", r.issues.map(\.feature) == [.sleep, .buttons] && r.settings == now)
}
do {
    let (sim, s) = fresh(); let now = try s.readSettings()
    var w = now; w[Slot(.left, .standard)] = .disabled
    let r = try s.apply(w, over: now)
    check("left click can't be lost", !w.hasLeftClick && r.issues.count == 1 && sim.writes.isEmpty)
    w[Slot(.scrollUp, .standard)] = .mouse(.left)
    check("a wheel notch isn't a left click", !w.hasLeftClick)
    w[Slot(.right, .standard)] = .mouse(.left)
    _ = try s.apply(w, over: now)
    check("swapped left click is written first", sim.writes.first?.arguments[1] == MouseButton.right.rawValue)
    w[Slot(.scrollUp, .standard)] = .hypershift
    check("wheel can't hold HyperShift", try s.apply(w, over: now).issues.count == 1)
}
do {
    let (sim, s) = fresh(); _ = try s.power(); sim.staleAnswers = 3
    check("leftover replies are skipped", try s.dpi() == DPI(1600))
}
do {
    let (sim, s) = fresh(); sim.silent = [0x0B0B, 0x020C, 0x0406, 0x0701]
    var lines: [String] = []; s.log = { lines.append($0) }
    let r = try s.readSettings()
    check("silent commands are left out, the rest still works",
          r.tracking == nil && r.buttons.isEmpty && r.stages == [DPI(1600)] && r.lowPowerPercent == nil && r.pollingHz == 1000)
    _ = try s.serial()
    check("the log hides the serial number", lines.count > 10 && !lines.contains { $0.contains("44 45 4d 4f") })
}
do {
    let (sim, s) = fresh(); let now = try s.readSettings(); sim.silent = [0x0703]
    var w = now; w.sleepSeconds = 600; w[Slot(.back, .standard)] = .disabled
    let r = try s.apply(w, over: now)
    check("a silent write doesn't stop the others", r.issues.map(\.feature) == [.sleep] && r.settings[Slot(.back, .standard)] == .disabled)
}
do {   // replies as a real V2 Pro gave them
    let (sim, s) = fresh(); let now = try s.readSettings()
    check("V2 button replies are accepted", now.buttons.count == 16 && now[Slot(.back, .standard)] == .mouse(.back))
    var w = now; w.tracking = Tracking(level: .high); w[Slot(.back, .standard)] = .key(.command, usage: 6)
    let r = try s.apply(w, over: now)
    check("smart tracking height, one layer only", r.issues.isEmpty && sim.registers[0x0B0B] == [0, 4, 1, 2]
          && sim.registers[0x0B03] == [0, 4, 0] && r.settings[Slot(.back, .hypershift)] == .mouse(.back))
    sim.sharesLayers = true
    w[Slot(.left, .hypershift)] = .disabled
    let t = try s.apply(w, over: r.settings)
    check("shared layers are noticed and the left click saved", !t.issues.isEmpty && t.settings[Slot(.left, .standard)] == .mouse(.left)
          && sim.buttons[Slot(.left, .standard)]?.prefix(3) == [1, 1, 1])
}
do {
    let c = DynamicSensitivity().curve
    check("curve passes its points and stays smooth", c.count == 250 && abs(c[19] - 1.1) < 0.001 && abs(c[69] - 1.35) < 0.001
          && c[249] == 1.5 && zip(c, c.dropFirst()).allSatisfy { $0 <= $1 + 0.0001 })
    check("flat curve stays flat", DynamicSensitivity(multipliers: [1, 1, 1, 1, 1]).curve.allSatisfy { abs($0 - 1) < 0.0001 })
    check("older saved settings still load", try JSONDecoder().decode(MouseSettings.self, from: Data(#"{"stages":[{"x":800,"y":800}],"activeStage":0,"buttons":[]}"#.utf8)).stages.count == 1)
}
check("landing stays below lift-off", { let t = Tracking(asymmetric: true, lift: 5, landing: 10); return t.lift == 5 && t.landing == 4 && t.with(lift: 1).lift == 2 }())

// Profiles
do {
    var book = ProfileBook(first: Profile(name: "Default", settings: MouseSettings()))
    let home = book.activeID
    book.add(Profile(name: "Default", settings: MouseSettings(), apps: []))
    let game = book.activeID
    check("duplicate names are numbered", book.active.name == "Default 2")
    book.link(.init(bundleID: "com.game", name: "Game"), to: game)
    book.choose(home)
    check("linked app switches", book.frontAppChanged(to: "com.game") && book.activeID == game && book.chosenID == home)
    check("leaving it switches back", book.frontAppChanged(to: "com.other") && book.activeID == home)
    check("no needless switch", !book.frontAppChanged(to: nil))
    book.link(.init(bundleID: "com.game", name: "Game"), to: home)
    check("an app has one profile", book.profiles.filter { !$0.apps.isEmpty }.map(\.id) == [home])
    book.chooseNext(); check("next profile", book.activeID == game)
    book.remove(game); check("removing the active one falls back", book.activeID == home)
    book.remove(home); check("last profile stays", book.profiles.count == 1)
    var c = Configuration(); c[.viperV2Pro] = book
    check("configuration survives saving", try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(c)) == c)
}
do {
    var a = MouseSettings(pollingHz: nil), b = MouseSettings(pollingHz: 500, dongleLight: 2)
    b[Slot(.left, .standard)] = .mouse(.left); a.sleepSeconds = 60; b.sleepSeconds = 900
    a.fillGaps(from: b)
    check("gaps are filled, values kept", a.pollingHz == 500 && a.dongleLight == 2 && a.sleepSeconds == 60 && a.buttons.count == 1)
}

// Macros
do {
    var rec = MacroRecorder()
    rec.record(.keyDown(0), at: 10); rec.record(.keyUp(0), at: 10.05); rec.record(.keyDown(0x38), at: 10.05)
    check("recorder adds delays", rec.steps == [.keyDown(0), .delay(50), .keyUp(0), .keyDown(0x38)])
    var m = Macro(name: "m", steps: rec.steps, playback: .times(2), fixedDelay: 10)
    check("held keys are released, delays replaced", m.playable == [.keyDown(0), .delay(10), .keyUp(0), .keyDown(0x38), .keyUp(0x38)])
    m.fixedDelay = nil
    var s = MouseSettings(); s[Slot(.back, .standard)] = .app(.macro(m.id))
    check("exported profile carries its macros",
          ProfileFile(family: .viperV2Pro, profile: Profile(name: "p", settings: s), macros: [m, Macro(name: "other")]).macros == [m])
}
check("sensitivity match", Sensitivity.match(dpi: 1600, counts: 2000, referenceCounts: 1000, family: .viperV3Pro) == 800)
check("sensitivity match needs movement", Sensitivity.match(dpi: 1600, counts: 0, referenceCounts: 10, family: .viperV3Pro) == nil)

print(failures == 0 ? "All \(passed) checks passed." : "\(failures) of \(passed + failures) checks failed.")
exit(failures == 0 ? 0 : 1)
