import Foundation

/// The 90-byte feature report that Razer mice use for every setting.
public struct Report: Equatable {
    public static let size = 90
    public static let maxArguments = 80

    public enum Status: UInt8 {
        case new = 0, busy, success, failure, timeout, unsupported
    }

    public var status: UInt8 = 0
    public var transactionID: UInt8 = 0x1F
    public var dataSize: UInt8
    public var commandClass: UInt8
    public var commandID: UInt8
    public var arguments: [UInt8]

    public init(_ commandClass: UInt8, _ commandID: UInt8, size: UInt8, _ arguments: [UInt8] = []) {
        precondition(arguments.count <= Report.maxArguments)
        self.commandClass = commandClass
        self.commandID = commandID
        self.dataSize = size
        self.arguments = arguments + [UInt8](repeating: 0, count: Report.maxArguments - arguments.count)
    }

    public init?(bytes: [UInt8]) {
        guard bytes.count == Report.size, bytes[5] <= UInt8(Report.maxArguments) else { return nil }
        status = bytes[0]
        transactionID = bytes[1]
        dataSize = bytes[5]
        commandClass = bytes[6]
        commandID = bytes[7]
        arguments = Array(bytes[8..<88])
    }

    public var bytes: [UInt8] {
        var out: [UInt8] = [status, transactionID, 0, 0, 0, dataSize, commandClass, commandID]
        out += arguments
        out.append(out[2..<88].reduce(0, ^))
        out.append(0)
        return out
    }

    public var isWrite: Bool { commandID & 0x80 == 0 }

    public func answers(_ request: Report) -> Bool {
        commandClass == request.commandClass && commandID == request.commandID
    }
}

extension UInt16 {
    var bigEndianBytes: [UInt8] { [UInt8(self >> 8), UInt8(self & 0xFF)] }
    init(_ high: UInt8, _ low: UInt8) { self = UInt16(high) << 8 | UInt16(low) }
}

/// Constructors for every command the app sends.
public enum Command {
    static let store: UInt8 = 1      // the mouse's onboard memory
    static let sensor: UInt8 = 4     // the optical sensor's ID

    public static let firmware = Report(0x00, 0x81, size: 2)
    public static let serial = Report(0x00, 0x82, size: 22)
    public static let battery = Report(0x07, 0x80, size: 2)
    public static let charging = Report(0x07, 0x84, size: 2)

    public static let getSleep = Report(0x07, 0x83, size: 2)
    public static func setSleep(_ seconds: Int) -> Report {
        Report(0x07, 0x03, size: 2, UInt16(seconds).bigEndianBytes)
    }

    public static let getLowPower = Report(0x07, 0x81, size: 1)
    public static func setLowPower(raw: UInt8) -> Report { Report(0x07, 0x01, size: 1, [raw]) }

    public static func getDongleLight() -> Report {
        var r = Report(0x07, 0x90, size: 1); r.transactionID = 0xFF; return r
    }
    public static func setDongleLight(_ mode: UInt8) -> Report {
        var r = Report(0x07, 0x10, size: 1, [mode]); r.transactionID = 0xFF; return r
    }

    // Polling: the classic command tops out at 1000 Hz, the extended one at 8000 Hz.
    static let classicRates: [Int: UInt8] = [1000: 1, 500: 2, 125: 8]
    static let extendedRates: [Int: UInt8] = [8000: 1, 4000: 2, 2000: 4, 1000: 8, 500: 0x10, 250: 0x20, 125: 0x40]
    public static let getPolling = Report(0x00, 0x85, size: 1)
    public static let getPollingExtended = Report(0x00, 0xC0, size: 1)
    public static func setPolling(_ hz: Int) -> Report? {
        classicRates[hz].map { Report(0x00, 0x05, size: 1, [$0]) }
    }
    public static func setPollingExtended(_ hz: Int, slot: UInt8) -> Report? {
        extendedRates[hz].map { Report(0x00, 0x40, size: 2, [slot, $0]) }
    }

    public static let getDPI = Report(0x04, 0x85, size: 7, [store])
    public static func setDPI(_ dpi: DPI) -> Report {
        Report(0x04, 0x05, size: 7, [store] + UInt16(dpi.x).bigEndianBytes + UInt16(dpi.y).bigEndianBytes)
    }
    public static let getStages = Report(0x04, 0x86, size: 0x26, [store])
    public static func setStages(_ stages: [DPI], active: Int) -> Report {
        var args: [UInt8] = [store, UInt8(active + 1), UInt8(stages.count)]
        for (i, s) in stages.enumerated() {
            args += [UInt8(i + 1)] + UInt16(s.x).bigEndianBytes + UInt16(s.y).bigEndianBytes + [0, 0]
        }
        return Report(0x04, 0x06, size: 0x26, args)
    }

    // Lift-off. Smart tracking is mode 1 with a height of 0 to 2 (1, 2 or 3 mm). Separate lift-off
    // and landing is mode 4 plus two level bytes, which the mouse can't be asked for afterwards.
    static let smartMode: UInt8 = 1, asymmetricMode: UInt8 = 4
    public static func setSensorState(_ on: Bool) -> Report { Report(0x0B, 0x03, size: 3, [0, sensor, on ? 1 : 0]) }
    public static let getLift = Report(0x0B, 0x8B, size: 4, [0, sensor])
    public static func setLift(mode: UInt8, height: UInt8) -> Report { Report(0x0B, 0x0B, size: 4, [0, sensor, mode, height]) }
    public static func setLevels(lift: Int, landing: Int) -> Report {
        Report(0x0B, 0x05, size: 11, [0, sensor, UInt8(lift - 1), UInt8(landing - 1)])
    }

    public static let getRotation = Report(0x0B, 0x94, size: 3, [1])
    public static func setRotation(_ degrees: Int) -> Report {
        Report(0x0B, 0x14, size: 3, [1, degrees == 0 ? 0 : 1, UInt8(bitPattern: Int8(degrees))])
    }

    public static let getDynamicState = Report(0x0B, 0x90, size: 2, [store])
    public static func setDynamicState(_ on: Bool) -> Report { Report(0x0B, 0x10, size: 2, [store, on ? 1 : 0]) }
    public static let getDynamicMode = Report(0x0B, 0x91, size: 2, [store])
    public static func setDynamicMode(_ m: DynamicSensitivity.Mode) -> Report { Report(0x0B, 0x11, size: 2, [store, UInt8(m.rawValue)]) }
    /// Up to eight curve values, starting at `offset`.
    public static func setCurve(_ values: ArraySlice<Float>, offset: Int) -> Report {
        let bytes = values.flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v.bitPattern >> (8 * UInt32($0))) } }
        return Report(0x0B, 0x13, size: 0x25,
                      [store, UInt8(DynamicSensitivity.Mode.custom.rawValue), UInt8(DynamicSensitivity.samples), UInt8(offset), UInt8(values.count)] + bytes)
    }

    public static func getButton(_ b: MouseButton, _ layer: Layer) -> Report {
        Report(0x02, 0x8C, size: 10, [store, b.rawValue, layer.rawValue])
    }
    /// `payload` is the function type, its data length, then up to five data bytes.
    public static func setButton(_ b: MouseButton, _ layer: Layer, payload: [UInt8]) -> Report {
        Report(0x02, 0x0C, size: 10, [store, b.rawValue, layer.rawValue] + payload)
    }
}
