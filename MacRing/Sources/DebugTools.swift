import AppKit
import ApplicationServices

/// Geliştirme teşhisi: kendi pencerelerimizin erişilebilirlik ağacını dosyaya döker ve öğelere basar.
/// macring://debug/dump · macring://debug/press?path=0.1.2 · macring://debug/value?path=…&text=…
enum DebugTools {
    @MainActor static func handle(_ url: URL) {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let q = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let cmd = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let out = ConfigStore.supportDirectory.appendingPathComponent("debug.txt")
        DispatchQueue.global(qos: .userInitiated).async {
            let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 3)
            var text = ""
            switch cmd {
            case "dump":
                text = dump(app)
            case "press":
                if let el = resolve(app, q["path"] ?? "") {
                    text = "press \(q["path"] ?? ""): \(AXUIElementPerformAction(el, kAXPressAction as CFString).rawValue)"
                } else { text = "bulunamadı" }
            case "value":
                if let el = resolve(app, q["path"] ?? "") {
                    let r = AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, (q["text"] ?? "") as CFString)
                    text = "value: \(r.rawValue)"
                } else { text = "bulunamadı" }
            case "flow":
                // ör. steps=press:0.1;wait:0.8;title:Uygulama;dump  (menü açıkken de çalışsın diye tek iş parçacığında)
                for step in (q["steps"] ?? "").split(separator: ";") {
                    let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                    let arg = parts.count > 1 ? parts[1] : ""
                    switch parts[0] {
                    case "press":
                        let r = resolve(app, arg).map { AXUIElementPerformAction($0, kAXPressAction as CFString).rawValue }
                        text += "press \(arg): \(r.map(String.init) ?? "yok")\n"
                    case "title":
                        let r = find(app, title: arg).map { AXUIElementPerformAction($0, kAXPressAction as CFString).rawValue }
                        text += "title \(arg): \(r.map(String.init) ?? "yok")\n"
                    case "wait":
                        Thread.sleep(forTimeInterval: Double(arg) ?? 0.5)
                    case "dump":
                        text += dump(app) + "\n"
                    default:
                        text += "? \(step)\n"
                    }
                }
            default:
                text = "bilinmeyen komut"
            }
            try? text.write(to: out, atomically: true, encoding: .utf8)
        }
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success, let v else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func dump(_ root: AXUIElement) -> String {
        var lines: [String] = []
        func walk(_ el: AXUIElement, _ path: [Int], _ depth: Int) {
            guard depth < 40, lines.count < 3000 else { return }
            let role = attr(el, kAXRoleAttribute)
            let title = attr(el, kAXTitleAttribute)
            let desc = attr(el, kAXDescriptionAttribute)
            let value = String(attr(el, kAXValueAttribute).prefix(60))
            let label = [title, desc, value].filter { !$0.isEmpty }.joined(separator: " | ")
            lines.append(String(repeating: "  ", count: depth) + "[\(path.map(String.init).joined(separator: "."))] \(role) \(label)")
            for (i, c) in children(el).enumerated() { walk(c, path + [i], depth + 1) }
        }
        for (i, c) in children(root).enumerated() { walk(c, [i], 0) }
        return lines.joined(separator: "\n")
    }

    private static func find(_ root: AXUIElement, title: String, depth: Int = 0) -> AXUIElement? {
        guard depth < 40 else { return nil }
        for c in children(root) {
            if attr(c, kAXTitleAttribute) == title { return c }
            if let f = find(c, title: title, depth: depth + 1) { return f }
        }
        return nil
    }

    private static func resolve(_ root: AXUIElement, _ path: String) -> AXUIElement? {
        var el = root
        for part in path.split(separator: ".") {
            guard let i = Int(part) else { return nil }
            let ch = children(el)
            guard i < ch.count else { return nil }
            el = ch[i]
        }
        return el
    }
}
