import Foundation

/// Modifier bits as USB keyboards send them.
public struct KeyModifiers: OptionSet, Codable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let control = KeyModifiers(rawValue: 1)
    public static let shift = KeyModifiers(rawValue: 2)
    public static let option = KeyModifiers(rawValue: 4)
    public static let command = KeyModifiers(rawValue: 8)

    public var symbols: String {
        let folded = KeyModifiers(rawValue: (rawValue & 0xF) | (rawValue >> 4))
        return (folded.contains(.control) ? "⌃" : "") + (folded.contains(.option) ? "⌥" : "")
            + (folded.contains(.shift) ? "⇧" : "") + (folded.contains(.command) ? "⌘" : "")
    }
}

public enum DPIFunction: Codable, Equatable, Hashable {
    case up, down, cycleUp, cycleDown
    case stage(Int)      // 1-based
    case clutch(DPI)     // a temporary DPI while the button is held

    public var name: String {
        switch self {
        case .up: return "Next DPI stage"
        case .down: return "Previous DPI stage"
        case .cycleUp: return "Cycle DPI stages up"
        case .cycleDown: return "Cycle DPI stages down"
        case .stage(let n): return "DPI stage \(n)"
        case .clutch(let d): return "Hold for \(d.label) DPI"
        }
    }
}

/// Actions that the Mac app performs, so they only work while it is running.
public enum AppAction: Codable, Equatable, Hashable {
    case macro(UUID)
    case launch(path: String)
    case website(String)
    case text(String)
    case profile(UUID)
    case nextProfile
}

public enum ButtonAction: Codable, Equatable, Hashable {
    case disabled
    case mouse(MouseButton)
    case doubleClick
    case turbo(MouseButton, intervalMs: Int)
    case key(KeyModifiers, usage: UInt8)
    case media(UInt16)
    case dpi(DPIFunction)
    case hypershift
    case app(AppAction)
    /// Something another program stored that this app can't name. Kept as it is.
    case raw([UInt8])
}

public enum Media {
    public struct Key: Hashable { public let usage: UInt16; public let name: String }
    public static let all: [Key] = [
        Key(usage: 0xCD, name: "Play / pause"), Key(usage: 0xB5, name: "Next track"), Key(usage: 0xB6, name: "Previous track"),
        Key(usage: 0xE9, name: "Volume up"), Key(usage: 0xEA, name: "Volume down"), Key(usage: 0xE2, name: "Mute"),
        Key(usage: 0x6F, name: "Brightness up"), Key(usage: 0x70, name: "Brightness down"),
    ]
}

/// App actions reach the Mac as key combinations nobody types: F13 to F20 plus modifiers.
/// Each button, layer and mouse has its own, so both mice can be used at once.
public struct Trigger: Hashable {
    public let family: Family
    public let slot: Slot
    public init(_ family: Family, _ slot: Slot) { self.family = family; self.slot = slot }

    public static let all = Family.allCases.flatMap { f in Slot.all.map { Trigger(f, $0) } }
    private static let macKeys: [UInt16] = [0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]
    private var index: Int { MouseButton.allCases.firstIndex(of: slot.button)! }

    public var usage: UInt8 { 0x68 + UInt8(index) }
    public var macKeyCode: UInt16 { Trigger.macKeys[index] }
    public var modifiers: KeyModifiers {
        var m: KeyModifiers = [.control, .option]
        if slot.layer == .hypershift { m.insert(.shift) }
        if family == .viperV3Pro { m.insert(.command) }
        return m
    }
}

extension ButtonAction {
    /// Seven bytes: function type, data length, data.
    public func payload(for trigger: Trigger) -> [UInt8] {
        func pack(_ type: UInt8, _ data: [UInt8]) -> [UInt8] {
            [type, UInt8(data.count)] + data + [UInt8](repeating: 0, count: 5 - data.count)
        }
        switch self {
        case .disabled: return pack(0x00, [])
        case .mouse(let b): return pack(0x01, [b.rawValue])
        case .doubleClick: return pack(0x0B, [1])
        case .turbo(let b, let ms): return pack(0x0E, [b.rawValue] + UInt16(min(max(ms, 20), 5000)).bigEndianBytes)
        case .key(let m, let usage): return pack(0x02, [m.rawValue, usage])
        case .media(let usage): return pack(0x0A, usage.bigEndianBytes)
        case .hypershift: return pack(0x0C, [1])
        case .app: return pack(0x02, [trigger.modifiers.rawValue, trigger.usage])
        case .raw(let bytes): return Array((bytes + [UInt8](repeating: 0, count: 7)).prefix(7))
        case .dpi(let f):
            switch f {
            case .up: return pack(0x06, [1])
            case .down: return pack(0x06, [2])
            case .cycleUp: return pack(0x06, [6])
            case .cycleDown: return pack(0x06, [7])
            case .stage(let n): return pack(0x06, [3, UInt8(min(max(n, 1), 5))])
            case .clutch(let d): return pack(0x06, [5] + UInt16(d.x).bigEndianBytes + UInt16(d.y).bigEndianBytes)
            }
        }
    }

    public init(payload p: [UInt8]) {
        let raw = Array(p.prefix(7))
        guard raw.count == 7 else { self = .raw(raw); return }
        let length = Int(raw[1])
        let d = Array(raw[2...])
        switch (raw[0], length) {
        case (0x00, _): self = .disabled
        case (0x01, 1): self = MouseButton(rawValue: d[0]).map { .mouse($0) } ?? .raw(raw)
        case (0x0B, 1) where d[0] == 1: self = .doubleClick
        case (0x0E, 3): self = MouseButton(rawValue: d[0]).map { .turbo($0, intervalMs: Int(UInt16(d[1], d[2]))) } ?? .raw(raw)
        case (0x02, 2): self = .key(KeyModifiers(rawValue: d[0]), usage: d[1])
        case (0x0A, 2): self = .media(UInt16(d[0], d[1]))
        case (0x0C, 1): self = .hypershift
        case (0x06, 1):
            let simple: [UInt8: DPIFunction] = [1: .up, 2: .down, 6: .cycleUp, 7: .cycleDown]
            self = simple[d[0]].map { .dpi($0) } ?? .raw(raw)
        case (0x06, 2) where d[0] == 3: self = .dpi(.stage(Int(d[1])))
        case (0x06, 5) where d[0] == 5: self = .dpi(.clutch(DPI(Int(UInt16(d[1], d[2])), Int(UInt16(d[3], d[4])))))
        default: self = .raw(raw)
        }
    }

    public var needsHold: Bool {
        switch self {
        case .hypershift, .turbo, .dpi(.clutch): return true
        default: return false
        }
    }

    public func isAllowed(on button: MouseButton) -> Bool { button.canHold || !needsHold }
}
