import AppKit
import Combine

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case empty, keys, app, menu, open, shortcut, shell, text, folder

    var id: String { rawValue }

    var label: String {
        switch self {
        case .empty: "Boş"
        case .keys: "Kısayol gönder"
        case .app: "Uygulama"
        case .menu: "Uygulama menüsünden komut"
        case .open: "Dosya / klasör / web adresi"
        case .shortcut: "Apple Kestirmesi"
        case .shell: "Script"
        case .text: "Hazır metin yapıştır"
        case .folder: "Alt halka"
        }
    }

    var defaultSymbol: String {
        switch self {
        case .empty: "plus"
        case .keys: "keyboard"
        case .app: "app"
        case .menu: "filemenu.and.selection"
        case .open: "arrow.up.forward.square"
        case .shortcut: "square.2.layers.3d"
        case .shell: "terminal"
        case .text: "text.quote"
        case .folder: "circle.grid.cross"
        }
    }
}

struct RingAction: Codable, Identifiable, Hashable {
    var id = UUID()
    var kind: ActionKind = .empty
    var title: String = ""
    /// SF Symbol adı. Boşsa türün simgesi ya da (uygulama/dosya için) kendi simgesi kullanılır.
    var symbol: String?
    /// keys: "cmd+shift+4" · app: yol ya da bundle id · open: yol/URL · shortcut: ad · shell: komut · text: metin
    var value: String = ""
    var children: [RingAction]?

    static var empty: RingAction { RingAction() }

    init(id: UUID = UUID(), kind: ActionKind = .empty, title: String = "", symbol: String? = nil,
         value: String = "", children: [RingAction]? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.symbol = symbol
        self.value = value
        self.children = children
    }

    enum CodingKeys: String, CodingKey { case id, kind, title, symbol, value, children }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decodeIfPresent(ActionKind.self, forKey: .kind)) ?? .empty
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        symbol = try? c.decodeIfPresent(String.self, forKey: .symbol)
        value = (try? c.decodeIfPresent(String.self, forKey: .value)) ?? ""
        children = try? c.decodeIfPresent([RingAction].self, forKey: .children)
    }

    var keyCombo: KeyCombo? { kind == .keys ? KeyCombo(string: value) : nil }

    /// Halkanın ortasında başlığın altında görünen kısa açıklama.
    var subtitle: String {
        switch kind {
        case .empty: ""
        case .keys: keyCombo?.display ?? value
        case .app: AppResolver.displayName(for: value) ?? value
        case .menu: value
        case .open: value
        case .shortcut: value.isEmpty ? "" : "Kestirme: \(value)"
        case .shell: String(value.prefix(40))
        case .text: String(value.prefix(40))
        case .folder: "\(children?.filter { $0.kind != .empty }.count ?? 0) öğe"
        }
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        switch kind {
        case .app: return AppResolver.displayName(for: value) ?? kind.label
        case .open: return URL(fileURLWithPath: value).lastPathComponent
        case .shortcut where !value.isEmpty: return value
        case .menu where !value.isEmpty:
            let last = MenuBarReader.parse(value).last ?? value
            return last.hasSuffix("…") ? String(last.dropLast()) : last
        default: return kind == .empty ? "" : kind.label
        }
    }
}

/// Belirli bir uygulama öndeyken ana halkanın yerine açılan halka.
struct AppRing: Codable, Identifiable, Hashable {
    var id = UUID()
    var bundleID: String
    var name: String
    var path: String?
    var actions: [RingAction] = []

    init(id: UUID = UUID(), bundleID: String, name: String, path: String?, actions: [RingAction]) {
        self.id = id
        self.bundleID = bundleID
        self.name = name
        self.path = path
        self.actions = actions
    }

    enum CodingKeys: String, CodingKey { case id, bundleID, name, path, actions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        bundleID = try c.decode(String.self, forKey: .bundleID)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? bundleID
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        actions = (try? c.decodeIfPresent([RingAction].self, forKey: .actions)) ?? []
    }
}

extension RingAction {
    /// Aynı içerikli, yeni kimlikli kopya (alt halkalar dahil).
    func duplicated() -> RingAction {
        var a = self
        a.id = UUID()
        a.children = children?.map { $0.duplicated() }
        return a
    }
}

struct ClipboardSettings: Codable, Equatable {
    var enabled = true
    var limit = 200
    var hotkey: KeyCombo? = KeyCombo(string: "ctrl+alt+v")

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ClipboardSettings()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        limit = (try? c.decodeIfPresent(Int.self, forKey: .limit)) ?? d.limit
        hotkey = c.contains(.hotkey) ? (try? c.decodeIfPresent(KeyCombo.self, forKey: .hotkey)) : d.hotkey
    }
}

struct AppConfig: Codable, Equatable {
    var ringHotkey: KeyCombo? = AppConfig.defaultRingHotkey
    var slotCount = 8
    /// Kısayola bundan kısa basılırsa halka açık kalır (saniye).
    var holdThreshold = 0.25
    var actions: [RingAction] = AppConfig.defaultActions
    var clipboard = ClipboardSettings()
    var appRings: [AppRing] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        ringHotkey = c.contains(.ringHotkey) ? (try? c.decodeIfPresent(KeyCombo.self, forKey: .ringHotkey)) : d.ringHotkey
        slotCount = (try? c.decodeIfPresent(Int.self, forKey: .slotCount)) ?? d.slotCount
        holdThreshold = (try? c.decodeIfPresent(Double.self, forKey: .holdThreshold)) ?? d.holdThreshold
        actions = (try? c.decodeIfPresent([RingAction].self, forKey: .actions)) ?? d.actions
        clipboard = (try? c.decodeIfPresent(ClipboardSettings.self, forKey: .clipboard)) ?? d.clipboard
        // Tek bozuk uygulama halkası diğerlerini silmesin: tek tek çöz, bozukları atla.
        appRings = ((try? c.decodeIfPresent([Lossy<AppRing>].self, forKey: .appRings)) ?? []).compactMap(\.value)
    }

    static let slotChoices = [6, 8, 10, 12]

    /// ⌃⌥Space macOS'ta "sonraki giriş kaynağı" kısayolu olarak varsayılan açık; o yüzden ⌃⇧Space.
    static let defaultRingHotkey = KeyCombo(string: "ctrl+shift+space")
    static let legacyRingHotkey = KeyCombo(string: "ctrl+alt+space")

    static var defaultActions: [RingAction] {
        [
            RingAction(kind: .keys, title: "Kopyala", symbol: "doc.on.doc", value: "cmd+c"),
            RingAction(kind: .keys, title: "Yapıştır", symbol: "doc.on.clipboard", value: "cmd+v"),
            RingAction(kind: .keys, title: "Yinele", symbol: "arrow.uturn.forward", value: "cmd+shift+z"),
            RingAction(kind: .keys, title: "Ekran görüntüsü", symbol: "camera.viewfinder", value: "cmd+shift+4"),
            RingAction(kind: .keys, title: "Emoji", symbol: "face.smiling", value: "ctrl+cmd+space"),
            RingAction(kind: .keys, title: "Ekranı kilitle", symbol: "lock", value: "ctrl+cmd+q"),
            RingAction(kind: .keys, title: "Geri al", symbol: "arrow.uturn.backward", value: "cmd+z"),
            RingAction(kind: .keys, title: "Sekmeyi kapat", symbol: "xmark.square", value: "cmd+w"),
        ]
    }

    /// Her halkada en az `slotCount` öğe olsun ki boş dilimlerin kimliği sabit kalsın.
    mutating func normalize() {
        slotCount = min(12, max(4, slotCount))
        holdThreshold = min(1, max(0.1, holdThreshold))
        clipboard.limit = min(2000, max(10, clipboard.limit))
        let n = slotCount
        func pad(_ list: inout [RingAction]) {
            while list.count < n { list.append(.empty) }
            for i in list.indices where list[i].kind == .folder {
                var ch = list[i].children ?? []
                pad(&ch)
                list[i].children = ch
            }
        }
        pad(&actions)
        for i in appRings.indices { pad(&appRings[i].actions) }
    }

    func appRing(forBundleID bundleID: String?) -> AppRing? {
        guard let bundleID else { return nil }
        return appRings.first { $0.bundleID == bundleID }
    }

    /// `profile` nil ise ana halka, değilse o uygulamanın halkası.
    func rootActions(_ profile: UUID?) -> [RingAction] {
        guard let profile, let ring = appRings.first(where: { $0.id == profile }) else { return actions }
        return ring.actions
    }

    func actions(at path: [UUID], profile: UUID? = nil) -> [RingAction] {
        var list = rootActions(profile)
        for id in path {
            guard let f = list.first(where: { $0.id == id }), let ch = f.children else { return [] }
            list = ch
        }
        return list
    }

    func folderTitles(_ path: [UUID], profile: UUID? = nil) -> [String] {
        var list = rootActions(profile)
        var titles: [String] = []
        for id in path {
            guard let f = list.first(where: { $0.id == id }) else { break }
            titles.append(f.displayTitle)
            list = f.children ?? []
        }
        return titles
    }

    mutating func modifyActions(at path: [UUID], profile: UUID? = nil, _ body: (inout [RingAction]) -> Void) {
        func recurse(_ list: inout [RingAction], _ rest: ArraySlice<UUID>) {
            guard let first = rest.first else { body(&list); return }
            guard let i = list.firstIndex(where: { $0.id == first }) else { return }
            var ch = list[i].children ?? []
            recurse(&ch, rest.dropFirst())
            list[i].children = ch
        }
        if let profile {
            guard let i = appRings.firstIndex(where: { $0.id == profile }) else { return }
            recurse(&appRings[i].actions, path[...])
        } else {
            recurse(&actions, path[...])
        }
    }
}

@MainActor
final class ConfigStore: ObservableObject {
    static let shared = ConfigStore()

    @Published var config = AppConfig() {
        didSet {
            guard !isAdjusting else { return }
            var c = config
            c.normalize()
            if c != config {
                isAdjusting = true
                config = c
                isAdjusting = false
            }
            if !isLoading { scheduleSave() }
        }
    }

    @Published private(set) var loadError: String?

    private var isAdjusting = false
    private var isLoading = false
    private var saveWork: DispatchWorkItem?

    static var supportDirectory: URL {
        // Geliştirme/test için başka bir klasör kullanılabilir (gerçek geçmişe dokunmadan).
        let dir: URL
        if let custom = ProcessInfo.processInfo.environment["MACRING_SUPPORT_DIR"], !custom.isEmpty {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MacRing", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var fileURL: URL { Self.supportDirectory.appendingPathComponent("config.json") }

    func load() {
        isLoading = true
        defer { isLoading = false }
        loadError = nil
        guard let data = try? Data(contentsOf: fileURL) else {
            config = AppConfig()
            save()
            return
        }
        do {
            config = try JSONDecoder().decode(AppConfig.self, from: data)
        } catch {
            // Bozuk dosyanın üstüne yazmadan önce yedeğini al; sonra varsayılanlarla devam et.
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = Self.supportDirectory.appendingPathComponent("config.bozuk-\(stamp).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            loadError = "config.json okunamadı (\(error.localizedDescription)); yedeği: \(backup.lastPathComponent)"
            NSLog("MacRing: %@", loadError ?? "")
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? enc.encode(config) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

/// Çözülemeyen öğe için nil veren sarmalayıcı (dizinin geri kalanı kaybolmasın).
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// Uygulama değeri ya yol ("/Applications/Safari.app") ya da bundle id ("com.apple.Safari") olabilir.
enum AppResolver {
    static func url(for value: String) -> URL? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }
        if v.hasPrefix("/") || v.hasPrefix("~") {
            return URL(fileURLWithPath: (v as NSString).expandingTildeInPath)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: v)
    }

    static func displayName(for value: String) -> String? {
        guard let url = url(for: value) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
