import AppKit
import Carbon.HIToolbox

/// Bir tuş + değiştirici birleşimi. JSON'da okunur metin olarak saklanır: "ctrl+alt+space", "cmd+shift+4".
struct KeyCombo: Hashable, Codable {
    var keyCode: UInt16
    private var modifierRaw: UInt

    static let relevantMask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierRaw) }

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifierRaw = modifiers.intersection(Self.relevantMask).rawValue
    }

    init?(string: String) {
        let parts = string.lowercased()
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let keyName = parts.last, !keyName.isEmpty else { return nil }
        var mods: NSEvent.ModifierFlags = []
        for p in parts.dropLast() {
            switch p {
            case "cmd", "command", "⌘": mods.insert(.command)
            case "shift", "⇧": mods.insert(.shift)
            case "alt", "opt", "option", "⌥": mods.insert(.option)
            case "ctrl", "control", "⌃": mods.insert(.control)
            default: return nil
            }
        }
        guard let code = KeyCodes.code(for: keyName) else { return nil }
        self.init(keyCode: code, modifiers: mods)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let combo = KeyCombo(string: s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Geçersiz kısayol: \(s)")
        }
        self = combo
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(stringValue)
    }

    var stringValue: String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("ctrl") }
        if modifiers.contains(.option) { parts.append("alt") }
        if modifiers.contains(.shift) { parts.append("shift") }
        if modifiers.contains(.command) { parts.append("cmd") }
        parts.append(KeyCodes.name(for: keyCode))
        return parts.joined(separator: "+")
    }

    /// Ekranda gösterilecek biçim: ⌃⌥Space, ⌘⇧4
    var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + KeyCodes.displayName(for: keyCode)
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers.contains(.command) { m |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { m |= UInt32(shiftKey) }
        if modifiers.contains(.option) { m |= UInt32(optionKey) }
        if modifiers.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    var cgFlags: CGEventFlags {
        var f: CGEventFlags = []
        if modifiers.contains(.command) { f.insert(.maskCommand) }
        if modifiers.contains(.shift) { f.insert(.maskShift) }
        if modifiers.contains(.option) { f.insert(.maskAlternate) }
        if modifiers.contains(.control) { f.insert(.maskControl) }
        // Fiziksel klavye ok ve F tuşlarında bu bayrakları da gönderir; bazı sistem kısayolları bunları bekler.
        if KeyCodes.isArrow(keyCode) {
            f.insert(.maskNumericPad)
            f.insert(.maskSecondaryFn)
        } else if KeyCodes.isFunctionLike(keyCode) {
            f.insert(.maskSecondaryFn)
        }
        return f
    }
}

enum KeyCodes {
    private static let table: [(String, UInt16)] = [
        ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9),
        ("section", 10), ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17),
        ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("=", 24), ("9", 25), ("7", 26),
        ("-", 27), ("8", 28), ("0", 29), ("]", 30), ("o", 31), ("u", 32), ("[", 33), ("i", 34), ("p", 35),
        ("return", 36), ("l", 37), ("j", 38), ("'", 39), ("k", 40), (";", 41), ("\\", 42), (",", 43),
        ("/", 44), ("n", 45), ("m", 46), (".", 47), ("tab", 48), ("space", 49), ("`", 50), ("delete", 51),
        ("escape", 53), ("kpenter", 76),
        ("f1", 122), ("f2", 120), ("f3", 99), ("f4", 118), ("f5", 96), ("f6", 97), ("f7", 98), ("f8", 100),
        ("f9", 101), ("f10", 109), ("f11", 103), ("f12", 111), ("f13", 105), ("f14", 107), ("f15", 113),
        ("f16", 106), ("f17", 64), ("f18", 79), ("f19", 80), ("f20", 90),
        ("home", 115), ("pageup", 116), ("forwarddelete", 117), ("end", 119), ("pagedown", 121),
        ("left", 123), ("right", 124), ("down", 125), ("up", 126),
    ]

    private static let aliases: [String: String] = [
        "esc": "escape", "enter": "return", "backspace": "delete", "del": "forwarddelete",
        "minus": "-", "equal": "=", "comma": ",", "period": ".", "dot": ".", "slash": "/",
        "semicolon": ";", "quote": "'", "backslash": "\\", "grave": "`", "leftbracket": "[",
        "rightbracket": "]", "pgup": "pageup", "pgdn": "pagedown",
    ]

    private static let byName: [String: UInt16] = Dictionary(table, uniquingKeysWith: { a, _ in a })
    private static let byCode: [UInt16: String] = Dictionary(table.map { ($0.1, $0.0) }, uniquingKeysWith: { a, _ in a })

    private static let specialDisplay: [UInt16: String] = [
        49: "Space", 36: "↩", 76: "⌤", 48: "⇥", 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    static func code(for name: String) -> UInt16? {
        let n = aliases[name] ?? name
        if let c = byName[n] { return c }
        if n.hasPrefix("key"), let c = UInt16(n.dropFirst(3)) { return c }
        return nil
    }

    static func name(for code: UInt16) -> String { byCode[code] ?? "key\(code)" }

    static func isArrow(_ code: UInt16) -> Bool { (123...126).contains(code) }

    static func isFunctionLike(_ code: UInt16) -> Bool {
        if [115, 116, 117, 119, 121].contains(code) { return true }
        return name(for: code).range(of: #"^f\d+$"#, options: .regularExpression) != nil
    }

    static func displayName(for code: UInt16) -> String {
        if let s = specialDisplay[code] { return s }
        let n = name(for: code)
        if n.range(of: #"^f\d+$"#, options: .regularExpression) != nil { return n.uppercased() }
        if let ch = layoutCharacter(for: code) { return ch }
        return n.uppercased()
    }

    /// Klavye düzenine bakmadan (arka plan iş parçacığında güvenli) ad.
    static func fallbackDisplayName(for code: UInt16) -> String {
        if let s = specialDisplay[code] { return s }
        return name(for: code).uppercased()
    }

    /// Geçerli klavye düzeninde (ör. Türkçe Q) bu fiziksel tuşun üstünde yazan karakter.
    private static func layoutCharacter(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState,
                                  chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s.uppercased(with: Locale.current)
    }
}
