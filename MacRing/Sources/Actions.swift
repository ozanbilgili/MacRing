import AppKit
import ApplicationServices

enum Permissions {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Sistem "Erişilebilirlik" iznini sorar (izin yoksa macOS kendi penceresini gösterir).
    static func promptAccessibility() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// MacRing'in kendisi öne gelse bile (ayar penceresi, URL ile açılış) asıl hedef uygulamayı bilir.
@MainActor
enum FrontApp {
    private static var lastOther: NSRunningApplication?
    private static var observer: NSObjectProtocol?
    private static let myPID = ProcessInfo.processInfo.processIdentifier

    static func startTracking() {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != myPID {
            lastOther = front
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let app, app.processIdentifier != myPID { lastOther = app }
            }
        }
    }

    /// Kısayolun/komutun gitmesi gereken uygulama.
    static var target: NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != myPID { return front }
        return lastOther?.isTerminated == false ? lastOther : nil
    }

    /// MacRing öndeyse önce hedef uygulamayı öne getirir, sonra işi çalıştırır.
    static func restoreFocus(_ work: @escaping () -> Void) {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier == myPID, let other = target {
            other.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        }
    }
}

@MainActor
enum KeySender {
    private static let modifierMask: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]

    /// Kullanıcı halkanın kısayolundaki ⌃⌥'yi hâlâ basılı tutuyor olabilir; bırakmasını kısa süre bekle,
    /// yoksa gönderdiğimiz ⌘C, ⌃⌥⌘C gibi algılanabilir.
    static func send(_ combo: KeyCombo, completion: (() -> Void)? = nil) {
        guard Permissions.isTrusted else {
            Permissions.promptAccessibility()
            return
        }
        let deadline = Date().addingTimeInterval(0.8)
        func attempt() {
            let held = CGEventSource.flagsState(.hidSystemState).intersection(modifierMask)
            if held.isEmpty || Date() > deadline {
                post(combo)
                completion?()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { attempt() }
            }
        }
        attempt()
    }

    private static func post(_ combo: KeyCombo) {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: combo.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: combo.keyCode, keyDown: false) else { return }
        down.flags = combo.cgFlags
        up.flags = combo.cgFlags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    static let pasteCombo = KeyCombo(keyCode: 9, modifiers: .command) // ⌘V
}

@MainActor
enum Paster {
    /// Geçmişten bir öğeyi panoya koyar ve öndeki uygulamaya yapıştırır.
    static func paste(_ item: ClipItem) {
        ClipboardStore.shared.copyToPasteboard(item, bump: true)
        if Permissions.isTrusted { KeySender.send(KeySender.pasteCombo) }
    }

    /// Hazır metni yapıştırır, sonra panodaki önceki içeriği (tüm türleriyle) geri koyar.
    static func pasteSnippet(_ text: String) {
        let store = ClipboardStore.shared
        store.pollNow() // son 0,4 sn'de kopyalanan geçmişe girsin
        let saved = store.snapshotPasteboard()
        store.writeTransient(text)
        guard Permissions.isTrusted else { return }
        KeySender.send(KeySender.pasteCombo) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { store.restorePasteboard(saved) }
        }
    }
}

@MainActor
enum ActionRunner {
    static func run(_ action: RingAction) {
        switch action.kind {
        case .keys:
            if let combo = action.keyCombo { KeySender.send(combo) }
        case .app:
            openApp(action.value)
        case .menu:
            guard let front = FrontApp.target else { return }
            guard Permissions.isTrusted else { Permissions.promptAccessibility(); return }
            if !MenuBarReader.press(path: MenuBarReader.parse(action.value), pid: front.processIdentifier) {
                NSSound.beep()
            }
        case .open:
            openTarget(action.value)
        case .shortcut:
            guard !action.value.isEmpty else { return }
            launch("/usr/bin/shortcuts", ["run", action.value])
        case .shell:
            guard !action.value.isEmpty else { return }
            launch("/bin/zsh", ["-lc", action.value])
        case .text:
            Paster.pasteSnippet(action.value)
        case .folder, .empty:
            break
        }
    }

    /// Uygulamayı açar/öne getirir; zaten öndeyse gizler.
    static func openApp(_ value: String) {
        guard let url = AppResolver.url(for: value) else { NSSound.beep(); return }
        let bundleID = Bundle(url: url)?.bundleIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, bundleID != nil,
           front.bundleIdentifier == bundleID {
            front.hide()
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    static func targetURL(_ value: String) -> URL? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }
        if v.hasPrefix("/") || v.hasPrefix("~") {
            return URL(fileURLWithPath: (v as NSString).expandingTildeInPath)
        }
        if v.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*:"#, options: .regularExpression) != nil {
            return URL(string: v)
        }
        if v.contains("."), !v.contains(" ") { return URL(string: "https://" + v) }
        return nil
    }

    static func openTarget(_ value: String) {
        guard let url = targetURL(value) else { NSSound.beep(); return }
        NSWorkspace.shared.open(url)
    }

    static func launch(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        do { try p.run() } catch { NSSound.beep() }
    }
}

/// Uygulama ve dosya simgeleri için önbellek.
@MainActor
enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(forPath path: String) -> NSImage? {
        let p = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: p) else { return nil }
        if let c = cache.object(forKey: p as NSString) { return c }
        let img = NSWorkspace.shared.icon(forFile: p)
        cache.setObject(img, forKey: p as NSString)
        return img
    }

    static func appIcon(_ value: String) -> NSImage? {
        guard let url = AppResolver.url(for: value) else { return nil }
        return icon(forPath: url.path)
    }
}
