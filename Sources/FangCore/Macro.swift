import Foundation

public struct Macro: Codable, Equatable, Identifiable {
    public enum Step: Codable, Equatable {
        case keyDown(UInt16), keyUp(UInt16)          // Mac key codes
        case mouseDown(Int), mouseUp(Int)            // 0 left, 1 right, 2 middle…
        case delay(Int)                              // milliseconds
    }
    public enum Playback: Codable, Equatable, Hashable {
        case times(Int), whileHeld, toggle
    }

    public var id: UUID
    public var name: String
    public var steps: [Step]
    public var playback: Playback
    /// Replaces every recorded delay with this one, in milliseconds.
    public var fixedDelay: Int?

    public init(id: UUID = UUID(), name: String, steps: [Step] = [], playback: Playback = .times(1), fixedDelay: Int? = nil) {
        self.id = id; self.name = name; self.steps = steps; self.playback = playback; self.fixedDelay = fixedDelay
    }

    public static func name(of step: Step) -> String {
        func key(_ c: UInt16) -> String { Keys.mac(c)?.name ?? "Key \(c)" }
        func button(_ b: Int) -> String { b < 3 ? ["Left", "Right", "Middle"][b] + " button" : "Mouse button \(b + 1)" }
        switch step {
        case .keyDown(let c): return "Press \(key(c))"
        case .keyUp(let c): return "Release \(key(c))"
        case .mouseDown(let b): return "Press \(button(b))"
        case .mouseUp(let b): return "Release \(button(b))"
        case .delay(let ms): return "Wait \(ms) ms"
        }
    }

    /// The steps to play: delays adjusted, and anything left pressed released at the end.
    public var playable: [Step] {
        var out: [Step] = []
        var keys: [UInt16] = [], buttons: [Int] = []
        for step in steps {
            switch step {
            case .keyDown(let c): if !keys.contains(c) { keys.append(c) }
            case .keyUp(let c): keys.removeAll { $0 == c }
            case .mouseDown(let b): if !buttons.contains(b) { buttons.append(b) }
            case .mouseUp(let b): buttons.removeAll { $0 == b }
            case .delay(let ms):
                out.append(.delay(min(max(fixedDelay ?? ms, 1), 60_000)))
                continue
            }
            out.append(step)
        }
        out += keys.reversed().map { .keyUp($0) }
        out += buttons.reversed().map { .mouseUp($0) }
        return out
    }
}

/// Turns timed input events into macro steps.
public struct MacroRecorder {
    public private(set) var steps: [Macro.Step] = []
    private var last: TimeInterval?
    public init() {}

    public mutating func record(_ step: Macro.Step, at time: TimeInterval) {
        if let last {
            let ms = Int(((time - last) * 1000).rounded())
            if ms > 0 { steps.append(.delay(min(ms, 60_000))) }
        }
        last = time
        steps.append(step)
    }
}
