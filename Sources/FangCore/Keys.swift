import Foundation

/// Links the Mac's key codes to USB key codes and readable names.
public enum Keys {
    public struct Key: Hashable { public let mac: UInt16; public let usage: UInt8; public let name: String }

    public static let all: [Key] = {
        var out: [Key] = []
        func add(_ name: String, _ mac: UInt16, _ usage: UInt8) { out.append(Key(mac: mac, usage: usage, name: name)) }
        let letters: [UInt16] = [0x00, 0x0B, 0x08, 0x02, 0x0E, 0x03, 0x05, 0x04, 0x22, 0x26, 0x28, 0x25, 0x2E,
                                 0x2D, 0x1F, 0x23, 0x0C, 0x0F, 0x01, 0x11, 0x20, 0x09, 0x0D, 0x07, 0x10, 0x06]
        for (i, code) in letters.enumerated() { add(String(UnicodeScalar(UInt8(65 + i))), code, UInt8(4 + i)) }
        let digits: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D]
        for (i, code) in digits.enumerated() { add("\((i + 1) % 10)", code, UInt8(0x1E + i)) }
        add("Return", 0x24, 0x28); add("Escape", 0x35, 0x29); add("Delete", 0x33, 0x2A)
        add("Tab", 0x30, 0x2B); add("Space", 0x31, 0x2C); add("-", 0x1B, 0x2D); add("=", 0x18, 0x2E)
        add("[", 0x21, 0x2F); add("]", 0x1E, 0x30); add("\\", 0x2A, 0x31); add(";", 0x29, 0x33)
        add("'", 0x27, 0x34); add("`", 0x32, 0x35); add(",", 0x2B, 0x36); add(".", 0x2F, 0x37)
        add("/", 0x2C, 0x38); add("Caps Lock", 0x39, 0x39)
        let f: [UInt16] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
        for (i, code) in f.enumerated() { add("F\(i + 1)", code, UInt8(0x3A + i)) }
        let high: [UInt16] = [0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]
        for (i, code) in high.enumerated() { add("F\(i + 13)", code, UInt8(0x68 + i)) }
        add("Home", 0x73, 0x4A); add("Page Up", 0x74, 0x4B); add("Forward Delete", 0x75, 0x4C)
        add("End", 0x77, 0x4D); add("Page Down", 0x79, 0x4E)
        add("→", 0x7C, 0x4F); add("←", 0x7B, 0x50); add("↓", 0x7D, 0x51); add("↑", 0x7E, 0x52)
        add("Keypad /", 0x4B, 0x54); add("Keypad *", 0x43, 0x55); add("Keypad -", 0x4E, 0x56)
        add("Keypad +", 0x45, 0x57); add("Keypad Enter", 0x4C, 0x58)
        let pad: [UInt16] = [0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C, 0x52]
        for (i, code) in pad.enumerated() { add("Keypad \((i + 1) % 10)", code, UInt8(0x59 + i)) }
        add("Keypad .", 0x41, 0x63)
        add("Control", 0x3B, 0xE0); add("Shift", 0x38, 0xE1); add("Option", 0x3A, 0xE2); add("Command", 0x37, 0xE3)
        add("Right Control", 0x3E, 0xE4); add("Right Shift", 0x3C, 0xE5)
        add("Right Option", 0x3D, 0xE6); add("Right Command", 0x36, 0xE7)
        return out
    }()

    private static let byMac = Dictionary(uniqueKeysWithValues: all.map { ($0.mac, $0) })
    private static let byUsage = Dictionary(uniqueKeysWithValues: all.map { ($0.usage, $0) })
    public static func mac(_ code: UInt16) -> Key? { byMac[code] }
    public static func usage(_ usage: UInt8) -> Key? { byUsage[usage] }

    /// Ready-made Mac shortcuts. These are stored in the mouse and work without the app.
    public static let shortcuts: [(name: String, modifiers: KeyModifiers, usage: UInt8)] = [
        ("Copy", .command, 0x06), ("Paste", .command, 0x19), ("Cut", .command, 0x1B), ("Undo", .command, 0x1D),
        ("Select all", .command, 0x04), ("Save", .command, 0x16), ("Find", .command, 0x09),
        ("New tab", .command, 0x17), ("Close window or tab", .command, 0x1A),
        ("Switch app", .command, 0x2B), ("Spotlight", .command, 0x2C),
        ("Mission Control", .control, 0x52), ("App windows", .control, 0x51),
        ("Space to the left", .control, 0x50), ("Space to the right", .control, 0x4F),
        ("Screenshot tools", [.command, .shift], 0x22), ("Lock screen", [.command, .control], 0x14),
    ]
}
