import Foundation

public enum Family: String, Codable, CaseIterable, Hashable {
    case viperV2Pro, viperV3Pro

    public var name: String { self == .viperV2Pro ? "Viper V2 Pro" : "Viper V3 Pro" }
    public var maxDPI: Int { self == .viperV2Pro ? 30_000 : 35_000 }
    public var dpiStep: Int { self == .viperV2Pro ? 50 : 1 }
    /// Rotation and dynamic sensitivity. The V2 Pro refuses both.
    public var hasMotionTools: Bool { self == .viperV3Pro }

    public func clampDPI(_ value: Int) -> Int {
        let rounded = Int((Double(value) / Double(dpiStep)).rounded()) * dpiStep
        return min(max(rounded, 100), maxDPI)
    }
}

public struct Product: Equatable {
    public let pid: Int
    public let family: Family
    public let connection: String
    public let wireless: Bool
    public let extendedPolling: Bool
    public let dongleLight: Bool
    /// Time the receiver needs between a request and its answer.
    public let waitMicros: UInt32

    public var rates: [Int] { extendedPolling ? [125, 500, 1000, 2000, 4000, 8000] : [125, 500, 1000] }

    /// The highest rate this connection supports that doesn't exceed the wanted one.
    public func nearestRate(to hz: Int) -> Int { rates.last { $0 <= hz } ?? rates[0] }

    public static let vendorID = 0x1532
    public static let all: [Product] = [
        .init(pid: 0xA5, family: .viperV2Pro, connection: "Cable", wireless: false, extendedPolling: false, dongleLight: false, waitMicros: 31_000),
        .init(pid: 0xA6, family: .viperV2Pro, connection: "Wireless", wireless: true, extendedPolling: false, dongleLight: false, waitMicros: 31_000),
        .init(pid: 0xB3, family: .viperV2Pro, connection: "HyperPolling dongle", wireless: true, extendedPolling: true, dongleLight: true, waitMicros: 60_000),
        .init(pid: 0xC0, family: .viperV3Pro, connection: "Cable", wireless: false, extendedPolling: false, dongleLight: false, waitMicros: 31_000),
        .init(pid: 0xC1, family: .viperV3Pro, connection: "Wireless", wireless: true, extendedPolling: true, dongleLight: true, waitMicros: 60_000),
    ]
    public static func find(_ pid: Int) -> Product? { all.first { $0.pid == pid } }
}

public struct DPI: Codable, Equatable, Hashable {
    public var x: Int
    public var y: Int
    public init(_ x: Int, _ y: Int? = nil) { self.x = x; self.y = y ?? x }
    public var label: String { x == y ? "\(x)" : "\(x) × \(y)" }
}

public struct Tracking: Codable, Equatable {
    public enum Level: Int, Codable, CaseIterable, Hashable {
        case low, medium, high
        public var name: String { ["Low (1 mm)", "Medium (2 mm)", "High (3 mm)"][rawValue] }
    }
    public var asymmetric: Bool
    public var level: Level
    public private(set) var lift: Int      // 2...26
    public private(set) var landing: Int   // 1..<lift

    public init(asymmetric: Bool = false, level: Level = .low, lift: Int = 13, landing: Int = 12) {
        self.asymmetric = asymmetric
        self.level = level
        self.lift = min(max(lift, 2), 26)
        self.landing = min(max(landing, 1), self.lift - 1)
    }
    public func with(lift: Int? = nil, landing: Int? = nil) -> Tracking {
        Tracking(asymmetric: asymmetric, level: level, lift: lift ?? self.lift, landing: landing ?? self.landing)
    }
}

public enum MouseButton: UInt8, Codable, CaseIterable, Hashable {
    case left = 1, right, middle, back, forward
    case scrollUp = 0x09, scrollDown = 0x0A
    case dpi = 0x60

    public var name: String {
        switch self {
        case .left: return "Left button"
        case .right: return "Right button"
        case .middle: return "Wheel click"
        case .back: return "Side button, back"
        case .forward: return "Side button, front"
        case .scrollUp: return "Wheel up"
        case .scrollDown: return "Wheel down"
        case .dpi: return "DPI button (underneath)"
        }
    }
    /// Wheel notches have no "held" state.
    public var canHold: Bool { self != .scrollUp && self != .scrollDown }
    /// Functions a button can be given (everything except the DPI button itself).
    public static let outputs: [MouseButton] = [.left, .right, .middle, .back, .forward, .scrollUp, .scrollDown]
    public var outputName: String {
        switch self {
        case .left: return "Left click"
        case .right: return "Right click"
        case .middle: return "Middle click"
        case .back: return "Back"
        case .forward: return "Forward"
        case .scrollUp: return "Scroll up"
        case .scrollDown: return "Scroll down"
        case .dpi: return "DPI"
        }
    }
}

public enum Layer: UInt8, Codable, CaseIterable, Hashable {
    case standard, hypershift
    public var name: String { self == .standard ? "Standard" : "HyperShift" }
}

public struct Slot: Hashable, Codable {
    public let button: MouseButton
    public let layer: Layer
    public init(_ button: MouseButton, _ layer: Layer) { self.button = button; self.layer = layer }
    public static let all = Layer.allCases.flatMap { l in MouseButton.allCases.map { Slot($0, l) } }
}

/// Every setting in a profile. A nil value means this mouse didn't report the setting.
public struct MouseSettings: Codable, Equatable {
    public var stages: [DPI]
    public var activeStage: Int
    public var pollingHz: Int?
    public var tracking: Tracking?
    public var sleepSeconds: Int?
    public var lowPowerPercent: Int?
    public var dongleLight: Int?
    public var rotation: Int?
    public var dynamic: DynamicSensitivity?
    public private(set) var buttons: [Binding]

    public struct Binding: Codable, Equatable {
        public let slot: Slot
        public var action: ButtonAction
    }

    public init(stages: [DPI] = [400, 800, 1600, 3200, 6400].map { DPI($0) }, activeStage: Int = 2,
                pollingHz: Int? = nil, tracking: Tracking? = nil, sleepSeconds: Int? = nil,
                lowPowerPercent: Int? = nil, dongleLight: Int? = nil, buttons: [Slot: ButtonAction] = [:]) {
        self.stages = stages
        self.activeStage = activeStage
        self.pollingHz = pollingHz
        self.tracking = tracking
        self.sleepSeconds = sleepSeconds
        self.lowPowerPercent = lowPowerPercent
        self.dongleLight = dongleLight
        self.buttons = Slot.all.compactMap { s in buttons[s].map { Binding(slot: s, action: $0) } }
    }

    public subscript(slot: Slot) -> ButtonAction? {
        get { buttons.first { $0.slot == slot }?.action }
        set {
            // Kept in a fixed order, so equal settings always compare equal.
            var table = Dictionary(uniqueKeysWithValues: buttons.map { ($0.slot, $0.action) })
            table[slot] = newValue
            buttons = Slot.all.compactMap { s in table[s].map { Binding(slot: s, action: $0) } }
        }
    }

    /// What is written to the mouse: a HyperShift button has to hold HyperShift on both layers,
    /// or releasing it would never be noticed.
    public func effective(_ slot: Slot) -> ButtonAction? {
        self[Slot(slot.button, .standard)] == .hypershift ? .hypershift : self[slot]
    }

    /// A mouse without a left click is very hard to recover from, so that is never allowed.
    public var hasLeftClick: Bool {
        let standard = buttons.filter { $0.slot.layer == .standard }
        return standard.isEmpty || standard.contains { $0.action == .mouse(.left) && $0.slot.button.canHold }
    }

    /// Takes settings this one lacks from `other`, so a profile made over the cable gains
    /// wireless-only settings the first time the dongle is used.
    public mutating func fillGaps(from other: MouseSettings) {
        pollingHz = pollingHz ?? other.pollingHz
        tracking = tracking ?? other.tracking
        sleepSeconds = sleepSeconds ?? other.sleepSeconds
        lowPowerPercent = lowPowerPercent ?? other.lowPowerPercent
        dongleLight = dongleLight ?? other.dongleLight
        rotation = rotation ?? other.rotation
        dynamic = dynamic ?? other.dynamic
        for s in Slot.all where self[s] == nil { self[s] = other[s] }
    }
}
