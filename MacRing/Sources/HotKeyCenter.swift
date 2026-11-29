import AppKit
import Carbon.HIToolbox

/// Sistem geneli kısayollar (Carbon RegisterEventHotKey). Erişilebilirlik izni istemez,
/// basma ve bırakma olaylarını ayrı ayrı verir.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private struct Entry {
        var combo: KeyCombo
        var onPress: () -> Void
        var onRelease: () -> Void
        var ref: EventHotKeyRef?
    }

    nonisolated static let signature: OSType = 0x4D52_4E47 // 'MRNG'

    private var entries: [UInt32: Entry] = [:]
    private var handlerInstalled = false
    private var suspendCount = 0

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &hkID)
            guard err == noErr, hkID.signature == HotKeyCenter.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let id = hkID.id
            MainActor.assumeIsolated { HotKeyCenter.shared.dispatch(id: id, pressed: pressed) }
            return noErr
        }, specs.count, &specs, nil, nil)
    }

    @discardableResult
    func register(id: UInt32, combo: KeyCombo,
                  onPress: @escaping () -> Void, onRelease: @escaping () -> Void) -> OSStatus {
        installHandler()
        unregister(id: id)
        var entry = Entry(combo: combo, onPress: onPress, onRelease: onRelease, ref: nil)
        var status: OSStatus = noErr
        if suspendCount == 0 { status = carbonRegister(id: id, &entry) }
        entries[id] = entry
        return status
    }

    func unregister(id: UInt32) {
        if let ref = entries[id]?.ref { UnregisterEventHotKey(ref) }
        entries[id] = nil
    }

    func unregisterAll() {
        for id in Array(entries.keys) { unregister(id: id) }
    }

    /// Kısayol kaydederken kendi kısayollarımız tuşları yutmasın diye geçici olarak bırakılır.
    func suspend() {
        suspendCount += 1
        guard suspendCount == 1 else { return }
        for id in Array(entries.keys) {
            if let ref = entries[id]?.ref { UnregisterEventHotKey(ref) }
            entries[id]?.ref = nil
        }
    }

    func resume() {
        guard suspendCount > 0 else { return }
        suspendCount -= 1
        guard suspendCount == 0 else { return }
        for id in Array(entries.keys) {
            guard var e = entries[id] else { continue }
            _ = carbonRegister(id: id, &e)
            entries[id] = e
        }
    }

    private func carbonRegister(id: UInt32, _ entry: inout Entry) -> OSStatus {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(entry.combo.keyCode), entry.combo.carbonModifiers,
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        entry.ref = status == noErr ? ref : nil
        return status
    }

    private func dispatch(id: UInt32, pressed: Bool) {
        guard let e = entries[id] else { return }
        if pressed { e.onPress() } else { e.onRelease() }
    }

    static func describe(_ status: OSStatus, combo: KeyCombo) -> String {
        switch Int(status) {
        case eventHotKeyExistsErr: return "\(combo.display) başka bir uygulamada kullanılıyor"
        case eventHotKeyInvalidErr: return "macOS \(combo.display) kombinasyonuna izin vermiyor (⌘ ya da ⌃ ekle)"
        default: return "\(combo.display) kaydedilemedi (\(status))"
        }
    }
}

/// macOS'un kendi klavye kısayollarıyla (Spotlight, giriş kaynağı, emoji…) çakışma denetimi.
/// Sistem kısayolları uygulama kısayollarından önce yakalanır; çakışırsa halka hiç açılmaz.
enum SystemShortcuts {
    private static let names: [Int32: String] = [
        50: "Emoji ve semboller", 60: "Önceki giriş kaynağını seç", 61: "Giriş menüsünde sonraki kaynağı seç",
        64: "Spotlight", 65: "Finder arama penceresi",
    ]

    private typealias GetFn = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>,
                                              UnsafeMutablePointer<UInt32>) -> Int32
    private typealias EnabledFn = @convention(c) (Int32) -> Bool

    /// Canlı sistem durumu (CoreGraphics'in belgelenmemiş sembolik kısayol API'si; yoksa nil).
    private static let api: (get: GetFn, enabled: EnabledFn)? = {
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let g = dlsym(h, "CGSGetSymbolicHotKeyValue"),
              let e = dlsym(h, "CGSIsSymbolicHotKeyEnabled") else { return nil }
        return (unsafeBitCast(g, to: GetFn.self), unsafeBitCast(e, to: EnabledFn.self))
    }()

    private static let mask: UInt32 = 0x1E0000 // shift|ctrl|opt|cmd

    /// Çakışan etkin sistem kısayolunun adı.
    static func conflict(with combo: KeyCombo) -> String? {
        let target = UInt32(truncatingIfNeeded: combo.modifiers.rawValue) & mask
        if let api {
            for id: Int32 in 0..<300 {
                var ch: UInt16 = 0, code: UInt16 = 0
                var mods: UInt32 = 0
                guard api.get(id, &ch, &code, &mods) == 0, code == combo.keyCode,
                      mods & mask == target, api.enabled(id) else { continue }
                return names[id] ?? "macOS kısayolu #\(id)"
            }
            return nil
        }
        // Yedek: tercih dosyası (kayıt yoksa macOS varsayılanı etkin sayılır).
        let prefs = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
            .dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
        let defaults: [Int32: (Int, UInt32)] = [50: (49, 1_310_720), 60: (49, 262_144), 61: (49, 786_432),
                                                64: (49, 1_048_576), 65: (49, 1_572_864)]
        for (id, d) in defaults {
            let entry = prefs[String(id)] as? [String: Any]
            let enabled = (entry?["enabled"] as? Bool) ?? true
            let params = (entry?["value"] as? [String: Any])?["parameters"] as? [Int]
            let code = params.map { $0.count > 1 ? $0[1] : d.0 } ?? d.0
            let mods = params.map { $0.count > 2 ? UInt32($0[2]) : d.1 } ?? d.1
            if enabled && code == Int(combo.keyCode) && mods & mask == target { return names[id] }
        }
        return nil
    }

    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
