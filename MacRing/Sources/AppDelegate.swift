import AppKit
import Combine
import ServiceManagement
import SwiftUI

@main
enum MacRingMain {
    static func main() {
        MainActor.assumeIsolated {
            let args = CommandLine.arguments
            if args.contains("--diagnose") {
                ConfigStore.shared.load()
                let c = ConfigStore.shared.config
                for (name, combo) in [("halka", c.ringHotkey), ("pano", c.clipboard.hotkey)] {
                    guard let combo else { print("\(name): yok"); continue }
                    print("\(name): \(combo.display) [\(combo.stringValue)] çakışma: \(SystemShortcuts.conflict(with: combo) ?? "yok")")
                }
                print("dilim: \(c.slotCount) · uygulama halkası: \(c.appRings.count) · config: \(ConfigStore.shared.fileURL.path)")
                return
            }
            if let i = args.firstIndex(of: "--snapshot") {
                Snapshot.run(args: Array(args.dropFirst(i + 1)))
                return
            }
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.delegate = AppDelegate.shared
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let shared = AppDelegate()

    let ring = RingController()
    private var statusItem: NSStatusItem?
    private var cancellables = Set<AnyCancellable>()
    private var registeredHotkeys: (KeyCombo?, KeyCombo?, Bool)?
    private(set) var hotkeyErrors: [String] = []
    private var hotkeyStatus: [String] = []
    private var didLaunch = false
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        FrontApp.startTracking()
        ConfigStore.shared.load()
        migrateConflictingDefaultHotkey()
        ClipboardStore.shared.start()
        setupStatusItem()
        registerHotkeys()

        ConfigStore.shared.$config
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.registerHotkeysIfChanged() }
            .store(in: &cancellables)

        if !Permissions.isTrusted { Permissions.promptAccessibility() }
        configureLoginItemOnce()

        didLaunch = true
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs = []
            application(NSApp, open: urls)
        }
    }

    // MARK: - Kısayollar

    /// İlk sürüm ⌃⌥Space kaydetmişti; sistem kısayoluyla çakışıyorsa bir kez yeni varsayılana geç.
    private func migrateConflictingDefaultHotkey() {
        let store = ConfigStore.shared
        guard let legacy = AppConfig.legacyRingHotkey, let fresh = AppConfig.defaultRingHotkey,
              store.config.ringHotkey == legacy,
              SystemShortcuts.conflict(with: legacy) != nil,
              SystemShortcuts.conflict(with: fresh) == nil else { return }
        store.config.ringHotkey = fresh
    }

    private func registerHotkeysIfChanged() {
        let c = ConfigStore.shared.config
        let key = (c.ringHotkey, c.clipboard.hotkey, c.clipboard.enabled)
        if let r = registeredHotkeys, r.0 == key.0, r.1 == key.1, r.2 == key.2 { return }
        registerHotkeys()
    }

    func registerHotkeys() {
        let c = ConfigStore.shared.config
        registeredHotkeys = (c.ringHotkey, c.clipboard.hotkey, c.clipboard.enabled)
        hotkeyErrors = []
        hotkeyStatus = []
        let center = HotKeyCenter.shared
        center.unregisterAll()
        if let combo = c.ringHotkey {
            let st = center.register(id: 1, combo: combo,
                                     onPress: { [weak self] in self?.ring.hotkeyDown(.actions([]), keyCode: combo.keyCode) },
                                     onRelease: { [weak self] in self?.ring.hotkeyUp() })
            hotkeyStatus.append("halka \(combo.display): OSStatus \(st)")
            if st != noErr { hotkeyErrors.append(HotKeyCenter.describe(st, combo: combo)) }
        }
        if c.clipboard.enabled, let combo = c.clipboard.hotkey {
            let st = center.register(id: 2, combo: combo,
                                     onPress: { [weak self] in self?.ring.hotkeyDown(.clipboard(0), keyCode: combo.keyCode) },
                                     onRelease: { [weak self] in self?.ring.hotkeyUp() })
            hotkeyStatus.append("pano \(combo.display): OSStatus \(st)")
            if st != noErr { hotkeyErrors.append(HotKeyCenter.describe(st, combo: combo)) }
        }
        for combo in [c.ringHotkey, c.clipboard.enabled ? c.clipboard.hotkey : nil].compactMap({ $0 }) {
            if let name = SystemShortcuts.conflict(with: combo) {
                hotkeyErrors.append("\(combo.display), macOS'un “\(name)” kısayoluyla çakışabilir")
            }
        }
        for e in hotkeyErrors { NSLog("MacRing: %@", e) }
    }

    // MARK: - URL şeması (macring://ring, macring://clipboard, macring://settings)

    func application(_ application: NSApplication, open urls: [URL]) {
        // URL ile başlatılınca bu, applicationDidFinishLaunching'den önce gelir; kurulum bitene kadar beklet.
        guard didLaunch else { pendingURLs += urls; return }
        for url in urls where url.scheme == "macring" {
            switch url.host ?? url.path {
            case "ring": ring.openSticky(.actions([]))
            case "clipboard": ring.openSticky(.clipboard(0))
            case "settings": SettingsWindowController.shared.show()
            // Teşhis yolları dışarıdan (web sayfası, başka uygulama) tetiklenebilir; arayüze basabildikleri için
            // yalnız elle açılınca çalışır: defaults write com.ozanbilgili.macring debugURLs -bool true
            case "status" where Self.debugURLsEnabled: writeStatus()
            case "debug" where Self.debugURLsEnabled: DebugTools.handle(url)
            default: break
            }
        }
    }

    private static var debugURLsEnabled: Bool { UserDefaults.standard.bool(forKey: "debugURLs") }

    /// Çalışan uygulamanın durumunu dosyaya yazar (teşhis için: macring://status).
    private func writeStatus() {
        let lines = ["erişilebilirlik: \(Permissions.isTrusted)",
                     "pano erişimi reddedildi: \(ClipboardStore.shared.accessDenied)",
                     "giriş öğesi: \(SMAppService.mainApp.status.rawValue)",
                     menuProbe()] + hotkeyStatus + hotkeyErrors.map { "uyarı: " + $0 }
        let url = ConfigStore.supportDirectory.appendingPathComponent("status.txt")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func menuProbe() -> String {
        guard let front = NSWorkspace.shared.frontmostApplication else { return "öndeki uygulama: yok" }
        let entries = MenuBarReader.entries(pid: front.processIdentifier)
        let sample = entries.prefix(3).map { $0.display + ($0.shortcut.isEmpty ? "" : " (\($0.shortcut))") }
        return "menü okuma (\(front.localizedName ?? "?")): \(entries.count) komut · örnek: \(sample.joined(separator: " | "))"
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
    }

    // MARK: - Giriş öğesi

    private func configureLoginItemOnce() {
        let key = "loginItemConfigured"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        try? SMAppService.mainApp.register()
    }

    // MARK: - Menü çubuğu

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.make()
        item.button?.toolTip = "MacRing"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let c = ConfigStore.shared.config

        let ringItem = NSMenuItem(title: "Halkayı aç", action: #selector(openRing), keyEquivalent: "")
        if let k = c.ringHotkey { ringItem.title += "  (\(k.display))" }
        menu.addItem(ringItem)

        let clipItem = NSMenuItem(title: "Pano halkası", action: #selector(openClipboardRing), keyEquivalent: "")
        if let k = c.clipboard.hotkey, c.clipboard.enabled { clipItem.title += "  (\(k.display))" }
        menu.addItem(clipItem)

        let history = NSMenuItem(title: "Pano geçmişi", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let items = ClipboardStore.shared.items.prefix(15)
        if items.isEmpty {
            sub.addItem(NSMenuItem(title: c.clipboard.enabled ? "Boş" : "Kapalı", action: nil, keyEquivalent: ""))
        }
        for clip in items {
            let title = String(clip.preview.prefix(48)) + (clip.preview.count > 48 ? "…" : "")
            let mi = NSMenuItem(title: (clip.pinned ? "📌 " : "") + title, action: #selector(copyClip(_:)), keyEquivalent: "")
            mi.representedObject = clip.id
            mi.target = self
            if clip.kind == .image, let img = ClipboardStore.shared.thumbnail(for: clip, maxPixel: 64) {
                img.size = NSSize(width: 24, height: 24 * img.size.height / max(1, img.size.width))
                mi.image = img
            }
            sub.addItem(mi)
        }
        if !ClipboardStore.shared.items.isEmpty {
            sub.addItem(.separator())
            sub.addItem(NSMenuItem(title: "Geçmişi temizle (sabitlenenler kalır)", action: #selector(clearHistory), keyEquivalent: ""))
        }
        history.submenu = sub
        menu.addItem(history)

        menu.addItem(.separator())

        if !Permissions.isTrusted {
            menu.addItem(NSMenuItem(title: "⚠︎ Erişilebilirlik izni ver…", action: #selector(grantAccessibility), keyEquivalent: ""))
        }
        for err in hotkeyErrors {
            let mi = NSMenuItem(title: "⚠︎ " + err, action: #selector(openSettings), keyEquivalent: "")
            menu.addItem(mi)
        }
        if let err = ConfigStore.shared.loadError {
            menu.addItem(NSMenuItem(title: "⚠︎ " + err, action: #selector(openSettings), keyEquivalent: ""))
        }

        menu.addItem(NSMenuItem(title: "Ayarlar…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "MacRing'den çık", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        for mi in menu.items where mi.action != #selector(NSApplication.terminate(_:)) && mi.target == nil {
            mi.target = self
        }
        for mi in sub.items where mi.action == #selector(clearHistory) { mi.target = self }
    }

    @objc private func openRing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.ring.openSticky(.actions([])) }
    }

    @objc private func openClipboardRing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.ring.openSticky(.clipboard(0)) }
    }

    @objc private func copyClip(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let item = ClipboardStore.shared.items.first(where: { $0.id == id }) else { return }
        ClipboardStore.shared.copyToPasteboard(item, bump: true)
    }

    @objc private func clearHistory() { ClipboardStore.shared.clearUnpinned() }

    @objc private func grantAccessibility() {
        Permissions.promptAccessibility()
        Permissions.openAccessibilitySettings()
    }

    @objc private func openSettings() { SettingsWindowController.shared.show() }
}

/// Menü çubuğu simgesi: 8 dilimli küçük halka (şablon görsel, açık/koyu temaya uyar).
enum StatusIcon {
    static func make() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            let n = 8
            let outer: CGFloat = 8, inner: CGFloat = 4.6
            for i in 0..<n {
                let step = 360.0 / Double(n)
                let start = 90 - Double(i) * step - step / 2 + 7
                let end = start + step - 14
                let path = NSBezierPath()
                path.appendArc(withCenter: c, radius: outer, startAngle: start, endAngle: end)
                path.appendArc(withCenter: c, radius: inner, startAngle: end, endAngle: start, clockwise: true)
                path.close()
                NSColor.black.withAlphaComponent(i == 0 ? 1 : 0.85).setFill()
                path.fill()
            }
            NSBezierPath(ovalIn: NSRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2)).fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}

/// Geliştirme için: `MacRing --snapshot cikti.png [clipboard] [dark|light]` halkayı PNG olarak çizer.
@MainActor
enum Snapshot {
    static func run(args: [String]) {
        guard let out = args.first else { print("kullanım: --snapshot cikti.png [clipboard] [dark|light]"); exit(2) }
        _ = NSApplication.shared
        ConfigStore.shared.load()
        ClipboardStore.shared.load()
        let clipboard = args.contains("clipboard")
        let dark = !args.contains("light")
        let controller = RingController()
        let state = controller.snapshotState(clipboard: clipboard, hovered: 1)
        let g = controller.geometry
        let view = RingContent(state: state, geometry: g, glass: false)
            .background(Circle().fill(dark ? Color(white: 0.17) : Color(white: 0.93)))
            .padding(20)
            .background(dark ? Color(white: 0.08) : Color(white: 0.75))
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cg = renderer.cgImage else { print("çizilemedi"); exit(1) }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
        do {
            try png.write(to: URL(fileURLWithPath: out))
            print("yazıldı: \(out)")
        } catch {
            print("yazılamadı: \(error)")
            exit(1)
        }
    }
}
