import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(store: .shared, clipboard: .shared))
            let w = NSWindow(contentViewController: host)
            w.title = "MacRing Ayarları"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 760, height: 560))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var clipboard: ClipboardStore

    var body: some View {
        TabView {
            RingSettingsTab(store: store)
                .tabItem { Label("Halka", systemImage: "circle.circle") }
            ClipboardSettingsTab(store: store, clipboard: clipboard)
                .tabItem { Label("Pano", systemImage: "list.clipboard") }
            GeneralSettingsTab(store: store)
                .tabItem { Label("Genel", systemImage: "gearshape") }
        }
        .frame(width: 760, height: 560)
    }
}

// MARK: - Halka sekmesi

struct RingSettingsTab: View {
    @ObservedObject var store: ConfigStore
    /// nil = ana halka (tüm uygulamalar), değilse uygulamaya özel halka.
    @State private var profile: UUID?
    @State private var path: [UUID] = []
    @State private var selected = 0
    @State private var dropTarget: Int?
    @State private var confirmDelete = false
    @State private var addedNote: String?

    private var count: Int { store.config.slotCount }
    private let previewGeometry = RingGeometry(diameter: 250)

    private var currentRing: AppRing? {
        profile.flatMap { id in store.config.appRings.first { $0.id == id } }
    }

    private var actions: [RingAction] {
        var list = Array(store.config.actions(at: path, profile: profile).prefix(count))
        while list.count < count { list.append(.empty) }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            profileBar
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 14) {
                    breadcrumb
                    preview
                    addAppMenu
                    if let note = addedNote {
                        Text(note).font(.caption).foregroundStyle(.green)
                    }
                    Text(hintText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(20)
                .frame(width: 300)

                Divider()

                SlotEditor(action: binding(for: min(selected, count - 1)),
                           index: min(selected, count - 1),
                           appBundleID: currentRing?.bundleID,
                           onOpenFolder: { id in
                               path.append(id)
                               selected = 0
                           },
                           onMove: move)
                    .id((profile?.uuidString ?? "main") + path.map(\.uuidString).joined() + "-\(selected)")
            }
        }
        .onChange(of: profile) {
            path = []
            selected = 0
        }
        .confirmationDialog("\(currentRing?.name ?? "") halkası silinsin mi?", isPresented: $confirmDelete) {
            Button("Sil", role: .destructive) {
                store.config.appRings.removeAll { $0.id == profile }
                profile = nil
            }
        } message: {
            Text("Bu uygulamada yine ana halka açılır.")
        }
    }

    private var hintText: String {
        var s = "Düzenlemek için bir dilime tıkla. Finder'dan uygulama ya da dosya sürükleyip bir dilime de bırakabilirsin."
        if let ring = currentRing {
            s = "Bu halka yalnız \(ring.name) öndeyken açılır; diğer uygulamalarda ana halka çıkar.\n" + s
        }
        return s
    }

    @ViewBuilder private var profileBar: some View {
        HStack(spacing: 10) {
            Text("Halka:").foregroundStyle(.secondary)
            Picker("Halka", selection: $profile) {
                Label("Tüm uygulamalar (ana halka)", systemImage: "circle.circle").tag(UUID?.none)
                if !store.config.appRings.isEmpty { Divider() }
                ForEach(store.config.appRings) { ring in
                    Label {
                        Text(ring.name)
                    } icon: {
                        if let icon = ring.path.flatMap({ IconCache.icon(forPath: $0) }) ?? IconCache.appIcon(ring.bundleID),
                           let small = icon.copy() as? NSImage {
                            let _ = { small.size = NSSize(width: 16, height: 16) }()
                            Image(nsImage: small)
                        } else {
                            Image(systemName: "app")
                        }
                    }
                    .tag(Optional(ring.id))
                }
            }
            .labelsHidden()
            .frame(width: 260)

            Menu {
                Section("Açık uygulamalar") {
                    ForEach(RunningApps.list(), id: \.processIdentifier) { app in
                        Button(app.localizedName ?? app.bundleIdentifier ?? "?") {
                            if let url = app.bundleURL { addAppRing(url) }
                        }
                    }
                }
                Divider()
                Button("Diğer uygulama…") { if let url = pickApplication() { addAppRing(url) } }
            } label: {
                Label("Uygulamaya özel halka ekle", systemImage: "plus")
            }
            .fixedSize()

            Spacer()

            if currentRing != nil {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Bu halkayı sil", systemImage: "trash")
                }
            }
        }
    }

    private var addAppMenu: some View {
        Menu {
            Section("Açık uygulamalar") {
                ForEach(RunningApps.list(), id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier ?? "?") {
                        if let url = app.bundleURL { addAppToRing(url) }
                    }
                }
            }
            Divider()
            Button("Diğer uygulama…") { if let url = pickApplication() { addAppToRing(url) } }
        } label: {
            Label("Halkaya uygulama ekle", systemImage: "plus.app")
        }
        .menuStyle(.button)
        .buttonStyle(.glassProminent)
        .fixedSize()
    }

    /// Uygulamayı ilk boş dilime koyar; boş dilim yoksa halkayı büyütür (en fazla 12), o da doluysa seçili dilimi değiştirir.
    private func addAppToRing(_ url: URL) {
        let before = count
        var target = actions.firstIndex { $0.kind == .empty }
        if target == nil, let next = AppConfig.slotChoices.first(where: { $0 > before }) {
            store.config.slotCount = next
            target = before
        }
        let idx = target ?? min(selected, count - 1)
        assign(url, to: idx)
        let name = AppResolver.displayName(for: url.path) ?? url.deletingPathExtension().lastPathComponent
        addedNote = target == nil ? "\(name) eklendi: \(idx + 1). dilimin yerine"
                                  : "\(name) eklendi: \(idx + 1). dilim" + (count != before ? " · halka \(count) dilime büyüdü" : "")
    }

    @ViewBuilder private var breadcrumb: some View {
        HStack(spacing: 6) {
            if !path.isEmpty {
                Button {
                    path.removeLast()
                    selected = 0
                } label: { Image(systemName: "chevron.backward") }
                .buttonStyle(.borderless)
            }
            Text(([currentRing?.name ?? "Ana halka"] + store.config.folderTitles(path, profile: profile))
                .joined(separator: " › "))
                .font(.headline)
                .lineLimit(1)
            Spacer()
        }
        .frame(height: 22)
    }

    private var preview: some View {
        let state = RingState(slots: actions.enumerated().map { SlotDisplay.from($1, index: $0) },
                              hovered: selected,
                              center: path.isEmpty ? .clipboard : .back("Geri"),
                              showNumbers: true,
                              profileName: path.isEmpty ? currentRing?.name : nil)
        return RingContent(state: state, geometry: previewGeometry, dropTarget: dropTarget)
            .background {
                Rectangle().fill(Color.white.opacity(0.0001))
                    .glassEffect(.regular, in: Circle())
            }
            .contentShape(Circle())
            .onTapGesture(coordinateSpace: .local) { loc in
                if let idx = previewGeometry.index(at: loc, count: count) { selected = idx }
            }
            .onDrop(of: [.fileURL], delegate: RingDropDelegate(geometry: previewGeometry, count: count,
                                                               target: $dropTarget) { idx, url in
                assign(url, to: idx)
            })
    }

    private func binding(for index: Int) -> Binding<RingAction> {
        Binding(
            get: { actions[index] },
            set: { newValue in
                store.config.modifyActions(at: path, profile: profile) { list in
                    while list.count <= index { list.append(.empty) }
                    list[index] = newValue
                }
            }
        )
    }

    private func move(_ delta: Int) {
        let from = min(selected, count - 1)
        let to = (from + delta + count) % count
        store.config.modifyActions(at: path, profile: profile) { list in
            while list.count < count { list.append(.empty) }
            list.swapAt(from, to)
        }
        selected = to
    }

    private func assign(_ url: URL, to idx: Int) {
        var a = RingAction()
        if url.pathExtension.lowercased() == "app" {
            a.kind = .app
            a.value = url.path
            a.title = AppResolver.displayName(for: url.path) ?? url.deletingPathExtension().lastPathComponent
        } else {
            a.kind = .open
            a.value = url.path
            a.title = url.lastPathComponent
        }
        store.config.modifyActions(at: path, profile: profile) { list in
            while list.count <= idx { list.append(.empty) }
            a.id = list[idx].id
            list[idx] = a
        }
        selected = idx
    }

    /// Yeni uygulama halkası ana halkanın kopyasıyla başlar; sonra o uygulamaya göre değiştirilir.
    private func addAppRing(_ url: URL) {
        guard let bid = Bundle(url: url)?.bundleIdentifier else { NSSound.beep(); return }
        if let existing = store.config.appRings.first(where: { $0.bundleID == bid }) {
            profile = existing.id
            return
        }
        let ring = AppRing(bundleID: bid,
                           name: AppResolver.displayName(for: url.path) ?? bid,
                           path: url.path,
                           actions: store.config.actions.map { $0.duplicated() })
        store.config.appRings.append(ring)
        profile = ring.id
    }
}

@MainActor
func pickApplication() -> URL? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.canChooseDirectories = false
    return panel.runModal() == .OK ? panel.url : nil
}

struct RingDropDelegate: DropDelegate {
    let geometry: RingGeometry
    let count: Int
    @Binding var target: Int?
    let onDrop: (Int, URL) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? {
        target = geometry.index(at: info.location, count: count)
        return DropProposal(operation: target == nil ? .forbidden : .copy)
    }

    func dropExited(info: DropInfo) { target = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { target = nil }
        guard let idx = geometry.index(at: info.location, count: count),
              let provider = info.itemProviders(for: [.fileURL]).first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            DispatchQueue.main.async { onDrop(idx, url) }
        }
        return true
    }
}

struct SlotEditor: View {
    @Binding var action: RingAction
    let index: Int
    /// Uygulamaya özel halka düzenleniyorsa o uygulama.
    var appBundleID: String?
    var onOpenFolder: (UUID) -> Void
    var onMove: (Int) -> Void

    @State private var shortcuts: [String] = []
    @State private var showMenuPicker = false

    private var kindBinding: Binding<ActionKind> {
        Binding(get: { action.kind }, set: { k in
            guard k != action.kind else { return }
            var a = RingAction(id: action.id, kind: k)
            if k == .folder { a.children = [] }
            action = a
        })
    }

    var body: some View {
        Form {
            Section {
                Picker("Tür", selection: kindBinding) {
                    ForEach(ActionKind.allCases) { Text($0.label).tag($0) }
                }
                if action.kind != .empty {
                    TextField("Başlık", text: $action.title, prompt: Text(action.displayTitle))
                    valueEditor
                }
            } header: {
                Text("Dilim \(index + 1)")
            }

            if action.kind != .empty {
                Section("Simge") {
                    SymbolPicker(symbol: $action.symbol,
                                 ownIconLabel: (action.kind == .app || action.kind == .open) ? "Kendi simgesi" : nil)
                }
            }

            Section {
                HStack {
                    Button { onMove(-1) } label: { Label("Ters yöne taşı", systemImage: "arrow.counterclockwise") }
                    Button { onMove(1) } label: { Label("Saat yönüne taşı", systemImage: "arrow.clockwise") }
                    Spacer()
                    Button("Dilimi boşalt", role: .destructive) { action = RingAction(id: action.id) }
                        .disabled(action.kind == .empty)
                }
            }
        }
        .formStyle(.grouped)
        .task(id: action.kind) {
            if action.kind == .shortcut && shortcuts.isEmpty { shortcuts = await loadShortcuts() }
        }
    }

    @ViewBuilder private var valueEditor: some View {
        switch action.kind {
        case .keys:
            LabeledContent("Kısayol") {
                KeyRecorderView(combo: Binding(get: { KeyCombo(string: action.value) },
                                               set: { action.value = $0?.stringValue ?? "" }),
                                requireModifier: false)
            }
        case .app:
            LabeledContent("Uygulama") {
                HStack {
                    if let icon = IconCache.appIcon(action.value) {
                        Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                    }
                    Text(AppResolver.displayName(for: action.value) ?? "Seçilmedi")
                        .foregroundStyle(action.value.isEmpty ? .secondary : .primary)
                    Menu("Seç") {
                        Section("Açık uygulamalar") {
                            ForEach(RunningApps.list(), id: \.processIdentifier) { app in
                                Button(app.localizedName ?? app.bundleIdentifier ?? "?") {
                                    if let url = app.bundleURL { setApp(url) }
                                }
                            }
                        }
                        Divider()
                        Button("Diğer uygulama…") { if let url = pickApplication() { setApp(url) } }
                    }
                    .fixedSize()
                }
            }
            Text("Öndeyse tıklayınca gizlenir, değilse açılır.").font(.caption).foregroundStyle(.secondary)
        case .menu:
            LabeledContent("Komut") {
                HStack {
                    Text(action.value.isEmpty ? "Seçilmedi" : action.value)
                        .foregroundStyle(action.value.isEmpty ? .secondary : .primary)
                        .lineLimit(2)
                        .truncationMode(.head)
                    Button("Menüden seç…") { showMenuPicker = true }
                }
            }
            Text("Öndeki uygulamanın menüsündeki komutu seçer; kısayolu olmayan komutlar da olur. En iyi uygulamaya özel halkalarda çalışır.")
                .font(.caption).foregroundStyle(.secondary)
                .sheet(isPresented: $showMenuPicker) {
                    MenuPickerSheet(preferredBundleID: appBundleID) { entry in
                        let oldTitle = action.displayTitle
                        action.value = entry.display
                        if action.title.isEmpty || action.title == oldTitle {
                            let last = entry.path.last ?? ""
                            action.title = last.hasSuffix("…") ? String(last.dropLast()) : last
                        }
                    }
                }
        case .open:
            LabeledContent("Hedef") {
                HStack {
                    TextField("", text: $action.value, prompt: Text("https://… ya da ~/Belgeler"))
                        .labelsHidden()
                    Button("Seç…", action: pickFile)
                }
            }
        case .shortcut:
            if shortcuts.isEmpty {
                TextField("Kestirme adı", text: $action.value)
            } else {
                Picker("Kestirme", selection: $action.value) {
                    Text("Seç…").tag("")
                    if !action.value.isEmpty && !shortcuts.contains(action.value) {
                        Text(action.value).tag(action.value)
                    }
                    ForEach(shortcuts, id: \.self) { Text($0).tag($0) }
                }
            }
        case .shell:
            VStack(alignment: .leading, spacing: 4) {
                Text("Komut (zsh)").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $action.value)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 70)
            }
        case .text:
            VStack(alignment: .leading, spacing: 4) {
                Text("Yapıştırılacak metin").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $action.value).frame(height: 90)
            }
        case .folder:
            LabeledContent("İçerik") {
                Button("Alt halkayı düzenle") { onOpenFolder(action.id) }
            }
        case .empty:
            EmptyView()
        }
    }

    private func setApp(_ url: URL) {
        let oldName = AppResolver.displayName(for: action.value)
        action.value = url.path
        if action.title.isEmpty || action.title == oldName {
            action.title = AppResolver.displayName(for: url.path) ?? ""
        }
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        action.value = url.path
        if action.title.isEmpty { action.title = url.lastPathComponent }
    }
}

extension SlotEditor {
    func loadShortcuts() async -> [String] {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                p.arguments = ["list"]
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: []); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let names = String(decoding: data, as: UTF8.self)
                    .split(separator: "\n").map(String.init).filter { !$0.isEmpty }.sorted()
                cont.resume(returning: names)
            }
        }
    }
}

// MARK: - Kısayol kaydedici

struct KeyRecorderView: View {
    @Binding var combo: KeyCombo?
    var requireModifier: Bool

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggle) {
                Text(recording ? "Tuşlara bas…" : (combo?.display ?? "Kaydetmek için tıkla"))
                    .font(.system(.body, design: .rounded).weight(combo == nil ? .regular : .semibold))
                    .frame(minWidth: 130)
            }
            .tint(recording ? .accentColor : nil)
            if combo != nil && !recording {
                Button { combo = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Kısayolu kaldır")
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { e in
            let mods = e.modifierFlags.intersection(KeyCombo.relevantMask)
            if e.keyCode == 53 && mods.isEmpty { stop(); return nil }
            if requireModifier && mods.intersection([.command, .control, .option]).isEmpty {
                NSSound.beep()
                return nil
            }
            combo = KeyCombo(keyCode: e.keyCode, modifiers: mods)
            stop()
            return nil
        }
    }

    private func stop() {
        guard recording || monitor != nil else { return }
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if recording { HotKeyCenter.shared.resume() }
        recording = false
    }
}

// MARK: - Simge seçici

struct SymbolPicker: View {
    @Binding var symbol: String?
    var ownIconLabel: String?

    static let suggestions = [
        "doc.on.doc", "doc.on.clipboard", "arrow.uturn.backward", "arrow.uturn.forward", "camera.viewfinder",
        "face.smiling", "xmark.square", "lock", "magnifyingglass", "globe", "safari", "folder",
        "terminal", "envelope", "message", "music.note", "playpause", "speaker.wave.2", "moon", "sun.max",
        "macwindow", "rectangle.split.2x1", "square.and.arrow.up", "trash", "star", "bolt", "link", "calendar",
        "note.text", "paintbrush", "scissors", "printer", "mic", "video", "photo", "gearshape",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("SF Symbol adı", text: Binding(get: { symbol ?? "" },
                                                         set: { symbol = $0.isEmpty ? nil : $0 }),
                          prompt: Text(ownIconLabel ?? "ör. star.fill"))
                if let s = symbol, NSImage(systemSymbolName: s, accessibilityDescription: nil) == nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help("Bu adla bir simge yok")
                }
                if let label = ownIconLabel {
                    Button(label) { symbol = nil }.disabled(symbol == nil)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 12), spacing: 6) {
                ForEach(Self.suggestions, id: \.self) { name in
                    Button { symbol = name } label: {
                        Image(systemName: name)
                            .font(.system(size: 14))
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(symbol == name ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                    .help(name)
                }
            }
        }
    }
}

// MARK: - Pano sekmesi

struct ClipboardSettingsTab: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var clipboard: ClipboardStore

    var body: some View {
        Form {
            Section {
                Toggle("Pano geçmişini tut", isOn: $store.config.clipboard.enabled)
                Stepper("En fazla \(store.config.clipboard.limit) öğe sakla",
                        value: $store.config.clipboard.limit, in: 20...2000, step: 20)
                LabeledContent("Pano halkası kısayolu") {
                    KeyRecorderView(combo: $store.config.clipboard.hotkey, requireModifier: true)
                }
                if let combo = store.config.clipboard.hotkey, let name = SystemShortcuts.conflict(with: combo) {
                    ConflictNote(text: "\(combo.display), macOS'un “\(name)” kısayoluyla çakışabilir.")
                }
            }
            Section {
                LabeledContent("Kayıtlı") {
                    Text("\(clipboard.items.count) öğe · \(clipboard.items.filter(\.pinned).count) sabitlenmiş")
                }
                Button("Geçmişi temizle (sabitlenenler kalır)", role: .destructive) { clipboard.clearUnpinned() }
            }
            Section("Pano halkasında") {
                Text("Kısayola basılı tut, öğenin yönüne kaydır, bırak: öndeki uygulamaya yapıştırılır.")
                Text("Tekerlek ya da ← → ile eski sayfalar · Sağ tık ile sabitle · ⌫ ile sil · Tab ile ana halka")
                    .foregroundStyle(.secondary)
            }
            Section("Gizlilik") {
                Text("Kopyaladıkların yalnız bu Mac'te, Application Support/MacRing klasöründe durur; internete hiçbir şey gönderilmez. Şifre yöneticilerinin “gizli” olarak işaretlediği kopyalar kaydedilmez.")
                    .fixedSize(horizontal: false, vertical: true)
                if clipboard.accessDenied {
                    HStack {
                        Label("macOS pano okumasını engelliyor", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Gizlilik ayarlarını aç") { Permissions.openPrivacySettings() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Genel sekmesi

struct GeneralSettingsTab: View {
    @ObservedObject var store: ConfigStore
    @State private var trusted = Permissions.isTrusted
    @State private var loginEnabled = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                LabeledContent("Halka kısayolu") {
                    KeyRecorderView(combo: $store.config.ringHotkey, requireModifier: true)
                }
                if let combo = store.config.ringHotkey, let name = SystemShortcuts.conflict(with: combo) {
                    ConflictNote(text: "\(combo.display), macOS'un “\(name)” kısayoluyla çakışabilir. Halka açılmazsa o kısayolu kapat ya da burada başka bir tuş seç.")
                }
                Picker("Dilim sayısı", selection: $store.config.slotCount) {
                    ForEach(AppConfig.slotChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                LabeledContent("Kısa dokunuş eşiği") {
                    HStack {
                        Slider(value: $store.config.holdThreshold, in: 0.1...0.6)
                            .frame(width: 160)
                        Text("\(Int(store.config.holdThreshold * 1000)) ms").monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            } footer: {
                Text("Basılı tut → yöne kaydır → bırak. Kısa dokunursan halka açık kalır: tıkla, 1–9 ile seç, Esc ile kapat.")
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Mac açılınca başlat", isOn: Binding(get: { loginEnabled }, set: setLogin))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                HStack {
                    Label(trusted ? "Erişilebilirlik izni verildi" : "Erişilebilirlik izni gerekli",
                          systemImage: trusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(trusted ? .green : .orange)
                    Spacer()
                    if !trusted {
                        Button("İzin ver…") {
                            Permissions.promptAccessibility()
                            Permissions.openAccessibilitySettings()
                        }
                    }
                }
                if !trusted {
                    Text("Kısayol gönderme ve otomatik yapıştırma bu izin olmadan çalışmaz.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                HStack {
                    Button("Ayar dosyasını Finder'da göster") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                    }
                    Button("Ayarları dosyadan yeniden yükle") { store.load() }
                    Spacer()
                }
                if let err = store.loadError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            } footer: {
                Text("Diğer araçlardan açmak için: macring://ring · macring://clipboard · macring://settings")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in
            trusted = Permissions.isTrusted
            loginEnabled = SMAppService.mainApp.status == .enabled
        }
    }

    private func setLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        loginEnabled = SMAppService.mainApp.status == .enabled
    }
}

struct ConflictNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Klavye ayarları") { SystemShortcuts.openKeyboardSettings() }
                .controlSize(.small)
        }
    }
}

// MARK: - Menü komutu seçici

struct MenuPickerSheet: View {
    var preferredBundleID: String?
    var onPick: (MenuBarReader.Entry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var apps: [NSRunningApplication] = []
    @State private var pid: pid_t = 0
    @State private var entries: [MenuBarReader.Entry] = []
    @State private var query = ""
    @State private var loading = false

    private var filtered: [MenuBarReader.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.display.localizedCaseInsensitiveContains(q) || $0.shortcut.contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Menüden komut seç").font(.headline)
            HStack {
                Picker("Uygulama", selection: $pid) {
                    if apps.isEmpty { Text("Açık uygulama yok").tag(pid_t(0)) }
                    ForEach(apps, id: \.processIdentifier) { app in
                        Text(app.localizedName ?? "?").tag(app.processIdentifier)
                    }
                }
                .frame(maxWidth: 280)
                TextField("Ara", text: $query).textFieldStyle(.roundedBorder)
            }
            if !Permissions.isTrusted {
                Label("Menüleri okumak için Erişilebilirlik izni gerekli.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if let bid = preferredBundleID, !apps.contains(where: { $0.bundleIdentifier == bid }) {
                Text("Bu halkanın uygulaması şu an açık değil; menüsünü görmek için önce onu aç.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            List(filtered) { entry in
                Button {
                    onPick(entry)
                    dismiss()
                } label: {
                    HStack {
                        Text(entry.display).lineLimit(1)
                        Spacer()
                        Text(entry.shortcut).foregroundStyle(.secondary).monospaced()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if loading { ProgressView() }
                else if entries.isEmpty && pid != 0 { Text("Menü okunamadı").foregroundStyle(.secondary) }
            }
            HStack {
                Spacer()
                Button("Vazgeç") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
        .onAppear {
            apps = RunningApps.list()
            if let bid = preferredBundleID, let app = apps.first(where: { $0.bundleIdentifier == bid }) {
                pid = app.processIdentifier
            } else {
                pid = apps.first?.processIdentifier ?? 0
            }
        }
        .task(id: pid) {
            guard pid != 0 else { entries = []; return }
            loading = true
            let target = pid
            entries = await Task.detached { MenuBarReader.entries(pid: target) }.value
            loading = false
        }
    }
}
