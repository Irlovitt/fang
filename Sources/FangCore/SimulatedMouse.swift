import Foundation

/// A pretend mouse that answers like the real ones. Used by the checks and the app's demo mode.
public final class SimulatedMouse: Transport {
    public var stages: [UInt8]
    public var dpi: [UInt8]
    public var registers: [UInt16: [UInt8]]
    public var buttons: [Slot: [UInt8]] = [:]
    public var asleep = false
    /// Replies always name the HyperShift layer, like a real V2 Pro.
    public var namesOneLayer = false
    /// Both layers hold one action.
    public var sharesLayers = false
    public var curve = [UInt8](repeating: 0, count: 1000)
    public var busyAnswers = 0
    /// Commands that never get a reply, and how many times the previous reply is handed out first.
    public var silent: Set<UInt16> = []
    public var staleAnswers = 0
    private var previous = [UInt8](repeating: 0, count: Report.size)
    public var unsupportedClasses: Set<UInt8> = []
    public var ignoresWritesTo: Set<UInt16> = []
    public private(set) var writes: [Report] = []
    private var pending: [UInt8] = []

    public init(product: Product) {
        stages = [1, 3, 5]
        for (i, d) in [400, 800, 1600, 3200, 6400].enumerated() {
            let b = UInt16(d).bigEndianBytes
            stages += [UInt8(i + 1)] + b + b + [0, 0]
        }
        dpi = [1] + UInt16(1600).bigEndianBytes + UInt16(1600).bigEndianBytes + [0, 0]
        registers = [
            0x0001: [1, 12], 0x0002: Array((product.family == .viperV2Pro ? "DEMO-V2PRO" : "DEMO-V3PRO").utf8),
            0x0005: [1], 0x0040: [0, 8], 0x0700: [0, 199], 0x0704: [0, 0], 0x0703: [1, 0x2C], 0x0701: [0x26],
            0x0710: [1], 0x0B03: [0, 4, 0], 0x0B0B: [0, 4, 1, 1], 0x0B05: [0, 4, 0, 0],
        ]
        if product.family.hasMotionTools {
            registers[0x0B14] = [1, 0, 0]; registers[0x0B10] = [1, 0]; registers[0x0B11] = [1, 0]
        }
        namesOneLayer = product.family == .viperV2Pro
        for slot in Slot.all {
            buttons[slot] = (slot.button == .dpi ? ButtonAction.dpi(.cycleUp) : .mouse(slot.button)).payload(for: Trigger(product.family, slot))
        }
    }

    public func exchange(_ request: [UInt8], waitMicros: UInt32) throws -> [UInt8] {
        guard var r = Report(bytes: request), request[88] == request[2..<88].reduce(0, ^) else { throw MouseError.badAnswer }
        r.status = Report.Status.success.rawValue
        let key = UInt16(r.commandClass) << 8 | UInt16(r.commandID & 0x7F)
        func fill(_ data: [UInt8]) { r.arguments.replaceSubrange(0..<data.count, with: data) }
        if asleep || silent.contains(key) {
            r.status = Report.Status.timeout.rawValue
        } else if unsupportedClasses.contains(r.commandClass) {
            r.status = Report.Status.unsupported.rawValue
        } else if r.isWrite {
            writes.append(r)
            if !ignoresWritesTo.contains(key) {
                switch key {
                case 0x0406: stages = Array(r.arguments[0..<0x26]); let a = 3 + (Int(stages[1]) - 1) * 7; dpi = [1] + stages[(a + 1)...(a + 4)] + [0, 0]
                case 0x0405: dpi = Array(r.arguments[0..<7])
                case 0x020C:
                    if let b = MouseButton(rawValue: r.arguments[1]), let l = Layer(rawValue: r.arguments[2]) {
                        buttons[Slot(b, l)] = Array(r.arguments[3..<10])
                        if sharesLayers { for other in Layer.allCases { buttons[Slot(b, other)] = Array(r.arguments[3..<10]) } }
                    }
                case 0x0B13:
                    let start = Int(r.arguments[3]) * 4, n = Int(r.arguments[4]) * 4
                    curve.replaceSubrange(start..<start + n, with: r.arguments[5..<5 + n])
                case 0x0B0B:
                    // Like the real thing: repeating the mode is "refused" but applied.
                    if registers[key]?[2] == r.arguments[2] { r.status = Report.Status.failure.rawValue }
                    registers[key] = Array(r.arguments[0..<4])
                default: registers[key] = Array(r.arguments[0..<Int(r.dataSize)])
                }
            }
        } else {
            switch key {
            case 0x0406: fill(stages)
            case 0x0405: fill(dpi)
            case 0x020C:
                if let b = MouseButton(rawValue: r.arguments[1]), let l = Layer(rawValue: r.arguments[2]), let p = buttons[Slot(b, l)] {
                    fill([1, b.rawValue, namesOneLayer ? 1 : l.rawValue] + p)
                }
            default:
                if let data = registers[key] { fill(data) } else { r.status = Report.Status.unsupported.rawValue }
            }
        }
        previous = pending.isEmpty ? previous : pending
        pending = r.bytes
        return busy() ?? pending
    }

    public func reread(waitMicros: UInt32) throws -> [UInt8] { busy() ?? pending }

    private func busy() -> [UInt8]? {
        if staleAnswers > 0 { staleAnswers -= 1; return previous }
        guard busyAnswers > 0 else { return nil }
        busyAnswers -= 1
        var b = pending
        b[0] = Report.Status.busy.rawValue
        return b
    }
}
