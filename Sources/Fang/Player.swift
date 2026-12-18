import AppKit
import FangCore

/// Plays macros and types text by sending the Mac keyboard and mouse events.
final class Player {
    private final class Run {
        let whileHeld: Bool
        init(whileHeld: Bool) { self.whileHeld = whileHeld }
        private let lock = NSLock()
        private var stopped = false
        var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        func stop() { lock.lock(); stopped = true; lock.unlock() }
    }

    private var runs: [Trigger: Run] = [:]

    static var allowed: Bool { AXIsProcessTrusted() }
    static func askPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    func press(_ macro: Macro, trigger: Trigger) {
        if let running = runs[trigger] {
            running.stop()
            runs[trigger] = nil
            if macro.playback == .toggle { return }
        }
        let run = Run(whileHeld: macro.playback == .whileHeld)
        runs[trigger] = run
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            Player.play(macro, run)
            DispatchQueue.main.async { if self?.runs[trigger] === run { self?.runs[trigger] = nil } }
        }
    }

    /// Looks only at what is running: the profile may have changed while the button was down.
    func release(_ trigger: Trigger) {
        if let run = runs[trigger], run.whileHeld { run.stop() }
    }

    func stopAll() {
        runs.values.forEach { $0.stop() }
        runs = [:]
    }

    func type(_ text: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let source = CGEventSource(stateID: .privateState)
            let units = Array(text.utf16)
            for start in stride(from: 0, to: units.count, by: 16) {
                let chunk = Array(units[start..<min(start + 16, units.count)])
                for down in [true, false] {
                    guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                    e.flags = []
                    e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                    e.post(tap: .cghidEventTap)
                }
                usleep(8000)
            }
        }
    }

    private static func play(_ macro: Macro, _ run: Run) {
        let steps = macro.playable
        guard !steps.isEmpty else { return }
        let source = CGEventSource(stateID: .privateState)
        var remaining: Int?
        if case .times(let n) = macro.playback { remaining = max(n, 1) }
        var keys: [UInt16] = [], buttons: [Int] = []

        while !run.isStopped, remaining != 0 {
            for step in steps {
                if run.isStopped { break }
                switch step {
                case .keyDown(let c): keys.append(c)
                case .keyUp(let c): keys.removeAll { $0 == c }
                case .mouseDown(let b): buttons.append(b)
                case .mouseUp(let b): buttons.removeAll { $0 == b }
                case .delay(let ms): wait(ms, run); continue
                }
                send(step, held: keys, source)
            }
            remaining = remaining.map { $0 - 1 }
            wait(5, run)   // keeps a macro without delays from flooding the Mac
        }
        // A macro stopped halfway must not leave anything pressed.
        while let c = keys.popLast() { send(.keyUp(c), held: keys, source) }
        while let b = buttons.popLast() { send(.mouseUp(b), held: keys, source) }
    }

    private static func wait(_ ms: Int, _ run: Run) {
        var left = ms
        while left > 0, !run.isStopped {
            let part = min(left, 20)
            usleep(UInt32(part * 1000))
            left -= part
        }
    }

    private static func flag(_ keyCode: UInt16) -> CGEventFlags? {
        switch keyCode {
        case 0x3B, 0x3E: return .maskControl
        case 0x38, 0x3C: return .maskShift
        case 0x3A, 0x3D: return .maskAlternate
        case 0x37, 0x36: return .maskCommand
        default: return nil
        }
    }

    private static func send(_ step: Macro.Step, held: [UInt16], _ source: CGEventSource?) {
        let event: CGEvent?
        switch step {
        case .keyDown(let c): event = CGEvent(keyboardEventSource: source, virtualKey: c, keyDown: true)
        case .keyUp(let c): event = CGEvent(keyboardEventSource: source, virtualKey: c, keyDown: false)
        case .mouseDown(let b): event = mouse(b, down: true, source)
        case .mouseUp(let b): event = mouse(b, down: false, source)
        case .delay: return
        }
        guard let event else { return }
        // The trigger's own modifiers may still be down, so only the macro's modifiers count.
        var flags = event.flags
        flags.subtract([.maskControl, .maskShift, .maskAlternate, .maskCommand])
        for c in held { if let f = flag(c) { flags.insert(f) } }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    private static func mouse(_ button: Int, down: Bool, _ source: CGEventSource?) -> CGEvent? {
        let place = CGEvent(source: nil)?.location ?? .zero
        let type: CGEventType
        let which: CGMouseButton
        switch button {
        case 0: type = down ? .leftMouseDown : .leftMouseUp; which = .left
        case 1: type = down ? .rightMouseDown : .rightMouseUp; which = .right
        default: type = down ? .otherMouseDown : .otherMouseUp; which = .center
        }
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: place, mouseButton: which)
        if button > 2 { e?.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button)) }
        return e
    }
}
