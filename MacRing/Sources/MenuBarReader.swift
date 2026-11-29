import AppKit
import ApplicationServices

/// Başka bir uygulamanın menü çubuğunu Erişilebilirlik API'siyle okur ve menü komutlarını tetikler.
/// Böylece kısayolu olmayan menü komutları da halkaya eklenebilir.
enum MenuBarReader {
    struct Entry: Identifiable, Hashable, Sendable {
        var id: String { path.joined(separator: separator) }
        let path: [String]
        let shortcut: String
        var display: String { path.joined(separator: separator) }
    }

    static let separator = " ▸ "

    static func parse(_ value: String) -> [String] {
        value.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Okuma

    nonisolated static func entries(pid: pid_t, maxDepth: Int = 3) -> [Entry] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.5)
        guard let menuBar = element(app, kAXMenuBarAttribute) else { return [] }
        var result: [Entry] = []
        for top in children(menuBar).dropFirst() { // Apple () menüsünü atla
            guard let title = string(top, kAXTitleAttribute), !title.isEmpty else { continue }
            walk(top, path: [title], depth: 1, maxDepth: maxDepth, into: &result)
        }
        return result
    }

    private nonisolated static func walk(_ el: AXUIElement, path: [String], depth: Int, maxDepth: Int,
                                         into result: inout [Entry]) {
        for child in children(el) {
            let role = string(child, kAXRoleAttribute)
            if role == kAXMenuRole as String {
                walk(child, path: path, depth: depth, maxDepth: maxDepth, into: &result)
                continue
            }
            guard role == kAXMenuItemRole as String,
                  let title = string(child, kAXTitleAttribute), !title.isEmpty else { continue }
            let sub = children(child)
            if sub.isEmpty {
                result.append(Entry(path: path + [title], shortcut: shortcut(child)))
            } else if depth < maxDepth {
                walk(child, path: path + [title], depth: depth + 1, maxDepth: maxDepth, into: &result)
            }
        }
    }

    private nonisolated static func shortcut(_ item: AXUIElement) -> String {
        var key = ""
        if let code = number(item, kAXMenuItemCmdVirtualKeyAttribute), code > 0 {
            key = KeyCodes.fallbackDisplayName(for: UInt16(code))
        } else if let ch = string(item, kAXMenuItemCmdCharAttribute), !ch.isEmpty {
            key = ch.uppercased()
        }
        guard !key.isEmpty else { return "" }
        let mods = number(item, kAXMenuItemCmdModifiersAttribute) ?? 0
        var s = ""
        if mods & 4 != 0 { s += "⌃" }
        if mods & 2 != 0 { s += "⌥" }
        if mods & 1 != 0 { s += "⇧" }
        if mods & 8 == 0 { s += "⌘" }
        return s + key
    }

    // MARK: Tetikleme

    /// Öndeki uygulamada menü komutunu seçer. Başarısızsa false.
    @discardableResult
    static func press(path: [String], pid: pid_t) -> Bool {
        guard !path.isEmpty else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.5)
        guard var current = element(app, kAXMenuBarAttribute) else { return false }
        for (i, title) in path.enumerated() {
            guard let found = findChild(current, title: title) else { return false }
            if i == path.count - 1 {
                return AXUIElementPerformAction(found, kAXPressAction as CFString) == .success
            }
            current = found
        }
        return false
    }

    private nonisolated static func findChild(_ el: AXUIElement, title: String) -> AXUIElement? {
        for child in children(el) {
            if string(child, kAXRoleAttribute) == kAXMenuRole as String {
                if let f = findChild(child, title: title) { return f }
                continue
            }
            if string(child, kAXTitleAttribute) == title { return child }
        }
        return nil
    }

    // MARK: AX yardımcıları

    private nonisolated static func value(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v
    }

    private nonisolated static func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = value(el, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private nonisolated static func children(_ el: AXUIElement) -> [AXUIElement] {
        (value(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private nonisolated static func string(_ el: AXUIElement, _ name: String) -> String? {
        value(el, name) as? String
    }

    private nonisolated static func number(_ el: AXUIElement, _ name: String) -> Int? {
        (value(el, name) as? NSNumber)?.intValue
    }
}

enum RunningApps {
    @MainActor
    static func list() -> [NSRunningApplication] {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleURL != nil && $0.processIdentifier != me }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
    }
}
