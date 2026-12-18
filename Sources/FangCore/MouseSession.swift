import Foundation

/// Sends one report and returns the mouse's 90-byte answer.
public protocol Transport: AnyObject {
    func exchange(_ request: [UInt8], waitMicros: UInt32) throws -> [UInt8]
    /// Reads the pending answer again, for a mouse that was still busy.
    func reread(waitMicros: UInt32) throws -> [UInt8]
}

public enum MouseError: Error, Equatable {
    case needsPermission
    case disconnected
    case asleep
    case unsupported
    case rejected
    case badAnswer
    case io(Int32)
}

public enum Feature: String, CaseIterable, Codable, Hashable {
    case dpi, polling, tracking, rotation, dynamic, sleep, lowPower, dongleLight, buttons
    public var name: String {
        switch self {
        case .dpi: return "DPI"
        case .polling: return "Polling rate"
        case .tracking: return "Lift-off settings"
        case .rotation: return "Rotation"
        case .dynamic: return "Dynamic sensitivity"
        case .sleep: return "Sleep timer"
        case .lowPower: return "Low power mode"
        case .dongleLight: return "Dongle light"
        case .buttons: return "Button"
        }
    }
}

public struct ApplyIssue: Equatable {
    public let feature: Feature
    public let detail: String
    public var message: String { "\(feature.name): \(detail)" }
}

public struct Power: Equatable {
    public var percent: Int
    public var charging: Bool
    public init(percent: Int, charging: Bool) { self.percent = percent; self.charging = charging }
}

/// Reads and writes one mouse's settings. Not thread-safe: use it from one serial queue.
public final class MouseSession {
    public let product: Product
    private let transport: Transport
    /// Scales every wait. Checks run with 0.
    private let pace: Double
    /// Receives one line per exchange, for finding problems.
    public var log: ((String) -> Void)?

    public init(product: Product, transport: Transport, pace: Double = 1) {
        self.product = product
        self.transport = transport
        self.pace = pace
    }

    // MARK: Talking to the mouse

    @discardableResult
    func send(_ request: Report) throws -> Report {
        let wait = UInt32(Double(product.waitMicros) * pace)
        var failure = MouseError.badAnswer
        for attempt in 0..<3 {
            if attempt > 0 { usleep(wait) }
            var bytes = try transport.exchange(request.bytes, waitMicros: wait)
            // Until the mouse has replied, the receiver answers "busy", or hands out something
            // short or left over from the command before. Asking again gets the real reply.
            var tries = 1
            while !isFinal(bytes, for: request), tries < 6 {
                bytes = try transport.reread(waitMicros: wait * UInt32(tries))
                tries += 1
            }
            note(request, bytes, tries)
            guard let answer = Report(bytes: bytes), answer.answers(request) else { failure = .badAnswer; continue }
            switch Report.Status(rawValue: answer.status) {
            case .success: return answer
            case .busy where request.isWrite: return answer   // accepted; the read-back confirms it
            case .unsupported: throw MouseError.unsupported
            case .failure: failure = .rejected
            case .timeout, .busy, .new: failure = .asleep
            case nil: failure = .badAnswer
            }
        }
        throw failure
    }

    private func isFinal(_ bytes: [UInt8], for request: Report) -> Bool {
        guard let r = Report(bytes: bytes), r.answers(request) else { return false }
        return r.status > Report.Status.busy.rawValue
    }

    private func note(_ request: Report, _ bytes: [UInt8], _ tries: Int) {
        guard let log else { return }
        func hex(_ b: ArraySlice<UInt8>) -> String { b.map { String(format: "%02x", $0) }.joined(separator: " ") }
        let sent = request.bytes
        let secret = request == Command.serial
        let reply = secret && bytes.count > 8 ? hex(bytes[0..<8]) + " (serial number hidden)" : hex(bytes.prefix(26))
        log("sent \(hex(sent[0..<20])) | reply \(tries): \(bytes.count) bytes, \(reply)")
    }

    /// Whether a failed command is only about that command: nil means carry on without it.
    /// Trouble with the whole connection is thrown.
    private func settle(_ error: Error) throws {
        switch error as? MouseError {
        case .unsupported, .rejected: return
        case .asleep, .badAnswer:
            // Some mice simply never answer a command they don't know. If the battery still
            // answers, the mouse is awake and only this command is the problem.
            _ = try send(Command.battery)
        default: throw error
        }
    }

    /// nil when this mouse doesn't have the setting.
    private func optional<T>(_ body: () throws -> T) throws -> T? {
        do { return try body() } catch { try settle(error); return nil }
    }

    // MARK: Reading

    public func serial() throws -> String {
        let text = try send(Command.serial).arguments.prefix(22).prefix { $0 != 0 }
        return String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func firmware() throws -> String {
        let a = try send(Command.firmware).arguments
        return "\(a[0]).\(String(format: "%02d", a[1]))"
    }

    public func power() throws -> Power {
        let level = try send(Command.battery).arguments[1]
        let charging = try optional { try send(Command.charging).arguments[1] } ?? 0
        return Power(percent: Int((Double(level) / 255 * 100).rounded()), charging: charging != 0)
    }

    public func stages() throws -> (stages: [DPI], active: Int) {
        let a = try send(Command.getStages).arguments
        let count = min(Int(a[2]), 5)
        guard count > 0 else { throw MouseError.badAnswer }
        var stages: [DPI] = [], ids: [UInt8] = []
        for i in 0..<count {
            let p = 3 + i * 7
            ids.append(a[p])
            stages.append(DPI(Int(UInt16(a[p + 1], a[p + 2])), Int(UInt16(a[p + 3], a[p + 4]))))
        }
        let active = ids.firstIndex(of: a[1]) ?? min(max(Int(a[1]) - 1, 0), count - 1)
        return (stages, active)
    }

    public func dpi() throws -> DPI {
        let a = try send(Command.getDPI).arguments
        return DPI(Int(UInt16(a[1], a[2])), Int(UInt16(a[3], a[4])))
    }

    func polling() throws -> Int {
        let code: UInt8, table: [Int: UInt8]
        if product.extendedPolling {
            code = try send(Command.getPollingExtended).arguments[1]; table = Command.extendedRates
        } else {
            code = try send(Command.getPolling).arguments[0]; table = Command.classicRates
        }
        guard let hz = table.first(where: { $0.value == code })?.key else { throw MouseError.badAnswer }
        return hz
    }

    /// The mouse doesn't report its separate lift-off and landing levels, so those come from `known`.
    func tracking(known: Tracking? = nil) throws -> Tracking {
        let a = try send(Command.getLift).arguments
        let levels = known ?? Tracking()
        guard a[2] != Command.asymmetricMode else {
            return Tracking(asymmetric: true, level: levels.level, lift: levels.lift, landing: levels.landing)
        }
        return Tracking(asymmetric: false, level: .init(rawValue: Int(a[3])) ?? .low, lift: levels.lift, landing: levels.landing)
    }

    private func write(_ t: Tracking) throws {
        let (mode, height) = t.asymmetric ? (Command.asymmetricMode, UInt8(0)) : (Command.smartMode, UInt8(t.level.rawValue))
        // This order matters: with the state on, the mouse ignores a smart tracking height.
        try send(Command.setSensorState(t.asymmetric))
        // The mouse says "refused" when the mode stays the same, yet takes the height. The read-back decides.
        do { try send(Command.setLift(mode: mode, height: height)) } catch MouseError.rejected {}
        if t.asymmetric { try send(Command.setLevels(lift: t.lift, landing: t.landing)) }
    }

    func rotation() throws -> Int {
        let a = try send(Command.getRotation).arguments
        return a[1] == 0 ? 0 : Int(Int8(bitPattern: a[2]))
    }

    /// The custom curve isn't read back, so its points come from `known`.
    func dynamic(known: DynamicSensitivity? = nil) throws -> DynamicSensitivity {
        let on = try send(Command.getDynamicState).arguments[1] != 0
        let mode = DynamicSensitivity.Mode(rawValue: Int(try send(Command.getDynamicMode).arguments[1])) ?? .classic
        guard let known else { return DynamicSensitivity(on: on, mode: mode) }
        // While it's off the mode isn't written, so it can't be expected to match.
        return DynamicSensitivity(on: on, mode: on ? mode : known.mode, multipliers: known.multipliers)
    }

    private func write(_ d: DynamicSensitivity) throws {
        try send(Command.setDynamicState(d.on))
        guard d.on else { return }
        try send(Command.setDynamicMode(d.mode))
        guard d.mode == .custom else { return }
        let curve = d.curve
        for offset in stride(from: 0, to: curve.count, by: 8) {
            try send(Command.setCurve(curve[offset..<min(offset + 8, curve.count)], offset: offset))
        }
    }

    func sleepSeconds() throws -> Int {
        let a = try send(Command.getSleep).arguments
        return Int(UInt16(a[0], a[1]))
    }

    static func percent(_ raw: UInt8) -> Int { Int((Double(raw) / 255 * 100).rounded()) }
    static func raw(_ percent: Int) -> UInt8 { UInt8((Double(min(max(percent, 5), 100)) / 100 * 255).rounded()) }

    func buttonPayload(_ slot: Slot) throws -> [UInt8] {
        let a = try send(Command.getButton(slot.button, slot.layer)).arguments
        // The V2 Pro names the HyperShift layer in its reply whichever one was asked for.
        guard a[1] == slot.button.rawValue else { throw MouseError.badAnswer }
        return Array(a[3..<10])
    }

    public func readSettings() throws -> MouseSettings {
        let table: (stages: [DPI], active: Int)
        if let answer = try optional({ try stages() }) { table = answer } else { table = ([try dpi()], 0) }
        var s = MouseSettings(stages: table.stages, activeStage: table.active)
        s.pollingHz = try optional { try polling() }
        s.tracking = try optional { try tracking() }
        if product.family.hasMotionTools {
            s.rotation = try optional { try rotation() }
            s.dynamic = try optional { try dynamic() }
        }
        s.sleepSeconds = try optional { try sleepSeconds() }
        s.lowPowerPercent = try optional { MouseSession.percent(try send(Command.getLowPower).arguments[0]) }
        if product.dongleLight {
            s.dongleLight = try optional { Int(try send(Command.getDongleLight()).arguments[0]) }
        }
        for slot in Slot.all {
            guard let p = try optional({ try buttonPayload(slot) }) else { continue }
            s[slot] = ButtonAction(payload: p)
        }
        return s
    }

    // MARK: Writing

    /// Writes only what differs from `current`, reads each setting back, and puts the old value
    /// back when the mouse didn't take the new one. Returns what the mouse now holds.
    public func apply(_ wanted: MouseSettings, over current: MouseSettings) throws -> (settings: MouseSettings, issues: [ApplyIssue]) {
        var now = current
        var issues: [ApplyIssue] = []

        func change<T: Equatable>(_ feature: Feature, _ path: WritableKeyPath<MouseSettings, T?>, to value: T?,
                                  write: (T) throws -> Void, read: () throws -> T, describe: (T) -> String) throws {
            guard let value, let old = now[keyPath: path], old != value else { return }
            do {
                try write(value)
                let held = try read()
                now[keyPath: path] = held
                guard held != value else { return }
                issues.append(.init(feature: feature, detail: "the mouse kept \(describe(held)) instead of \(describe(value))."))
                if held != old { try write(old); now[keyPath: path] = try read() }
            } catch MouseError.unsupported {
                issues.append(.init(feature: feature, detail: "this mouse doesn't support the change."))
            } catch MouseError.rejected {
                issues.append(.init(feature: feature, detail: "the mouse refused \(describe(value))."))
            } catch {
                try settle(error)
                issues.append(.init(feature: feature, detail: "the mouse didn't answer."))
            }
        }

        // DPI stages
        var stages = wanted.stages.prefix(5).map { DPI(product.family.clampDPI($0.x), product.family.clampDPI($0.y)) }
        if stages.isEmpty { stages = now.stages }
        let active = min(max(wanted.activeStage, 0), stages.count - 1)
        if stages != now.stages || active != now.activeStage {
            do {
                try send(Command.setStages(stages, active: active))
                if try dpi() != stages[active] { try send(Command.setDPI(stages[active])) }
                let held = try self.stages()
                now.stages = held.stages
                now.activeStage = held.active
                if held.stages != stages {
                    issues.append(.init(feature: .dpi, detail: "the mouse kept \(held.stages.map(\.label).joined(separator: ", "))."))
                }
            } catch MouseError.unsupported {
                issues.append(.init(feature: .dpi, detail: "this mouse doesn't support the change."))
            } catch MouseError.rejected {
                issues.append(.init(feature: .dpi, detail: "the mouse refused these stages."))
            } catch {
                try settle(error)
                issues.append(.init(feature: .dpi, detail: "the mouse didn't answer."))
            }
        }

        try change(.polling, \.pollingHz, to: wanted.pollingHz.map(product.nearestRate), write: { hz in
            if product.extendedPolling {
                // Synapse sends this twice, once per slot.
                for slot in [UInt8(0), 1] {
                    if let r = Command.setPollingExtended(hz, slot: slot) { try send(r) }
                }
            } else if let r = Command.setPolling(hz) { try send(r) }
        }, read: polling, describe: { "\($0) Hz" })

        try change(.tracking, \.tracking, to: wanted.tracking, write: { try write($0) },
                   read: { try tracking(known: wanted.tracking) }, describe: { t in
            t.asymmetric ? "lift-off \(t.lift), landing \(t.landing)" : t.level.name.lowercased()
        })

        try change(.rotation, \.rotation, to: wanted.rotation.map { min(max($0, -30), 30) },
                   write: { try send(Command.setRotation($0)) }, read: rotation, describe: { "\($0)°" })

        try change(.dynamic, \.dynamic, to: wanted.dynamic, write: { try write($0) },
                   read: { try dynamic(known: wanted.dynamic) }, describe: { $0.on ? $0.mode.name : "off" })

        try change(.sleep, \.sleepSeconds, to: wanted.sleepSeconds.map { min(max($0, 60), 900) },
                   write: { try send(Command.setSleep($0)) }, read: sleepSeconds, describe: { "\($0 / 60) min" })

        try change(.lowPower, \.lowPowerPercent, to: wanted.lowPowerPercent.map { min(max($0, 5), 100) },
                   write: { try send(Command.setLowPower(raw: MouseSession.raw($0))) },
                   read: { MouseSession.percent(try send(Command.getLowPower).arguments[0]) }, describe: { "\($0)%" })

        if product.dongleLight {
            try change(.dongleLight, \.dongleLight, to: wanted.dongleLight.map { min(max($0, 1), 3) },
                       write: { try send(Command.setDongleLight(UInt8($0))) },
                       read: { Int(try send(Command.getDongleLight()).arguments[0]) }, describe: { "mode \($0)" })
        }

        guard wanted.hasLeftClick else {
            issues.append(.init(feature: .buttons, detail: "one button has to stay a left click, so no buttons were changed."))
            return (now, issues)
        }
        // New left clicks go first, so the mouse is never without one, even if it disconnects halfway.
        let order = Slot.all.filter { wanted.effective($0) == .mouse(.left) } + Slot.all.filter { wanted.effective($0) != .mouse(.left) }
        var touched: Set<MouseButton> = []
        for slot in order {
            guard let action = wanted.effective(slot), let held = now[slot] else { continue }
            let trigger = Trigger(product.family, slot)
            let new = action.payload(for: trigger), old = held.payload(for: trigger)
            guard action.isAllowed(on: slot.button) else {
                let issue = ApplyIssue(feature: .buttons, detail: "\(slot.button.name) can't do something that needs holding.")
                if !issues.contains(issue) { issues.append(issue) }
                continue
            }
            if new == old { now[slot] = action; continue }
            touched.insert(slot.button)
            do {
                try send(Command.setButton(slot.button, slot.layer, payload: new))
                if try buttonPayload(slot) == new { now[slot] = action; continue }
                try send(Command.setButton(slot.button, slot.layer, payload: old))
                issues.append(.init(feature: .buttons, detail: "\(slot.button.name) didn't keep its new action, so the old one is back."))
            } catch MouseError.unsupported {
                issues.append(.init(feature: .buttons, detail: "\(slot.button.name) can't be changed on this mouse."))
            } catch MouseError.rejected {
                issues.append(.init(feature: .buttons, detail: "the mouse refused the new action for \(slot.button.name)."))
            } catch {
                try settle(error)
                issues.append(.init(feature: .buttons, detail: "the mouse didn't answer about \(slot.button.name)."))
            }
        }
        // Make sure that changing one layer didn't change the other.
        for slot in Slot.all where touched.contains(slot.button) {
            guard let held = now[slot], let real = try optional({ try buttonPayload(slot) }),
                  real != held.payload(for: Trigger(product.family, slot)) else { continue }
            now[slot] = ButtonAction(payload: real)
            let issue = ApplyIssue(feature: .buttons, detail: "\(slot.button.name) has the same action on both layers on this mouse.")
            if !issues.contains(issue) { issues.append(issue) }
        }
        if !now.hasLeftClick {
            let left = Slot(.left, .standard)
            try send(Command.setButton(.left, .standard, payload: ButtonAction.mouse(.left).payload(for: Trigger(product.family, left))))
            now[left] = ButtonAction(payload: try buttonPayload(left))
            issues.append(.init(feature: .buttons, detail: "the left button is a left click again, because no other button was."))
        }
        return (now, issues)
    }
}
