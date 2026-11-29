import AppKit
import SwiftUI

/// Odak çalmayan yüzen panel: kısayollar alttaki uygulamaya gitsin diye uygulamayı öne getirmez.
final class RingPanel: NSPanel {
    init(size: CGFloat) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // cam kendi gölgesini çiziyor
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class RingController {
    enum Mode: Equatable {
        case actions([UUID])
        case clipboard(Int)

        var isClipboard: Bool { if case .clipboard = self { true } else { false } }
    }

    private enum Interaction { case hold, sticky }

    let model = RingModel()
    let geometry = RingGeometry(diameter: 300)
    private let padding: CGFloat = 14
    private var panelSize: CGFloat { geometry.diameter + padding * 2 }

    private var panel: RingPanel?
    private(set) var isVisible = false
    private var interaction: Interaction = .hold
    private var mode: Mode = .actions([])
    private var shownAt = Date.distantPast
    /// Panelin çizildiği merkez (ekran kenarında içeri kaydırılmış olabilir).
    private var center = NSPoint.zero
    /// Kısayola basıldığı andaki imleç; basılı tutma kipinde yön buradan ölçülür.
    private var anchor = NSPoint.zero
    /// Pano halkasında ekranda gösterilen öğeler (liste arada değişse de doğru öğeye işlem yapılsın).
    private var shownClipIDs: [UUID] = []
    private var holdKeyCode: UInt16? {
        didSet { holdKeySeenDown = false; holdKeyUpSince = nil }
    }
    private var holdKeySeenDown = false
    private var holdKeyUpSince: Date?
    private var trackTimer: Timer?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var scrollAccumulator: CGFloat = 0
    /// Öndeki uygulamaya özel halka (yoksa nil = ana halka).
    private var profile: UUID?

    private var config: AppConfig { ConfigStore.shared.config }
    private var slotCount: Int { config.slotCount }

    // MARK: - Panel

    private func ensurePanel() -> RingPanel {
        if let panel { return panel }
        let p = RingPanel(size: panelSize)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: panelSize, height: panelSize))
        let glass = NSGlassEffectView(frame: NSRect(x: padding, y: padding,
                                                    width: geometry.diameter, height: geometry.diameter))
        glass.cornerRadius = geometry.diameter / 2
        let host = NSHostingView(rootView: LiveRingView(model: model, geometry: geometry))
        host.frame = glass.bounds
        glass.contentView = host
        container.addSubview(glass)
        p.contentView = container
        panel = p
        return p
    }

    // MARK: - Giriş noktaları

    /// Kısayola basıldı: basılı tutma kipinde halkayı aç.
    func hotkeyDown(_ target: Mode, keyCode: UInt16) {
        if isVisible {
            if interaction == .sticky {
                if target.isClipboard == mode.isClipboard { hide() } else { switchMode(target) }
            }
            return
        }
        mode = target
        interaction = .hold
        holdKeyCode = keyCode
        pickProfile()
        show()
    }

    /// Kısayol bırakıldı: hedefteki dilimi çalıştır, kısa dokunuşta açık bırak.
    func hotkeyUp(releasedAt: Date = Date()) {
        guard isVisible, interaction == .hold else { return }
        holdKeyCode = nil
        track()
        if let idx = model.state.hovered {
            activate(idx)
        } else if releasedAt.timeIntervalSince(shownAt) < config.holdThreshold {
            becomeSticky()
        } else {
            hide()
        }
    }

    /// Menü ya da URL'den: halkayı açık kalacak şekilde göster.
    func openSticky(_ target: Mode) {
        if isVisible { hide() }
        mode = target
        interaction = .hold
        holdKeyCode = nil
        pickProfile()
        show()
        becomeSticky()
    }

    // MARK: - Göster / gizle

    private func show() {
        let p = ensurePanel()
        refresh()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        var c = mouse
        if let f = screen?.frame {
            let r = panelSize / 2
            c.x = min(max(c.x, f.minX + r), f.maxX - r)
            c.y = min(max(c.y, f.minY + r), f.maxY - r)
        }
        center = c
        anchor = mouse
        p.setFrame(NSRect(x: c.x - panelSize / 2, y: c.y - panelSize / 2, width: panelSize, height: panelSize),
                   display: false)
        model.state.hovered = nil
        model.state.centerHovered = false
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.09
            p.animator().alphaValue = 1
        }
        isVisible = true
        shownAt = Date()
        scrollAccumulator = 0
        startTracking()
        installLocalMonitor()
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        holdKeyCode = nil
        trackTimer?.invalidate()
        trackTimer = nil
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let o = activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        localMonitor = nil
        globalMonitor = nil
        activationObserver = nil
        panel?.orderOut(nil)
        model.state.showNumbers = false
    }

    private func becomeSticky() {
        interaction = .sticky
        holdKeyCode = nil
        model.state.showNumbers = true
        panel?.makeKey()
        if globalMonitor == nil {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        }
        if activationObserver == nil {
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                // URL ile açılınca macOS MacRing'i öne getirebilir; kendi etkinleşmemizi yok say.
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let isSelf = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier
                MainActor.assumeIsolated { if !isSelf { self?.hide() } }
            }
        }
    }

    // MARK: - İçerik

    private func switchMode(_ m: Mode) {
        mode = m
        refresh()
        track()
    }

    private func pickProfile() {
        profile = config.appRing(forBundleID: FrontApp.target?.bundleIdentifier)?.id
    }

    private func paddedActions(_ path: [UUID]) -> [RingAction] {
        var list = Array(config.actions(at: path, profile: profile).prefix(slotCount))
        while list.count < slotCount { list.append(.empty) }
        return list
    }

    private var clipPages: Int {
        max(1, Int(ceil(Double(ClipboardStore.shared.items.count) / Double(slotCount))))
    }

    private func clipItems(page: Int) -> [ClipItem] {
        let all = ClipboardStore.shared.items
        let start = page * slotCount
        guard start < all.count else { return [] }
        return Array(all[start..<min(all.count, start + slotCount)])
    }

    private func refresh() {
        var s = model.state
        s.hovered = nil
        s.pageText = nil
        s.emptyText = nil
        switch mode {
        case .actions(let path):
            s.isClipboard = false
            s.slots = paddedActions(path).enumerated().map { SlotDisplay.from($1, index: $0) }
            if path.isEmpty {
                s.center = .clipboard
            } else {
                s.center = .back(config.folderTitles(path, profile: profile).last ?? "")
            }
            s.profileName = profile.flatMap { id in config.appRings.first { $0.id == id }?.name }
        case .clipboard(var page):
            page = min(max(0, page), clipPages - 1)
            mode = .clipboard(page)
            s.isClipboard = true
            s.center = .actions
            s.profileName = nil
            let shown = clipItems(page: page)
            shownClipIDs = shown.map(\.id)
            var slots = shown.enumerated().map { SlotDisplay.from($1, index: $0) }
            while slots.count < slotCount { slots.append(SlotDisplay(id: slots.count, isEmpty: true)) }
            s.slots = slots
            if ClipboardStore.shared.items.isEmpty {
                s.emptyText = config.clipboard.enabled ? "Pano boş" : "Geçmiş kapalı"
            } else if clipPages > 1 {
                s.pageText = "\(page + 1) / \(clipPages)"
            }
        }
        model.state = s
    }

    // MARK: - İzleme

    private func startTracking() {
        trackTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
        RunLoop.main.add(t, forMode: .common)
        trackTimer = t
    }

    private func track() {
        guard isVisible else { return }
        // Bırakma olayı kaçarsa fiziksel tuş durumuna bak. Yalnız tuşu en az bir kez "basılı" gördüysek
        // güven (izin yoksa keyState hep false dönebilir; o zaman Carbon'un bırakma olayına kalırız).
        if interaction == .hold, let code = holdKeyCode {
            if CGEventSource.keyState(.hidSystemState, key: CGKeyCode(code)) {
                holdKeySeenDown = true
                holdKeyUpSince = nil
            } else if holdKeySeenDown {
                let since = holdKeyUpSince ?? Date()
                holdKeyUpSince = since
                if Date().timeIntervalSince(since) > 0.15 {
                    hotkeyUp(releasedAt: since)
                    return
                }
            }
        }
        let p = NSEvent.mouseLocation
        // Basılı tutarken yön imlecin başladığı yerden; açık kalan halkada çizilen halkanın merkezinden.
        let origin = interaction == .hold ? anchor : center
        let dx = p.x - origin.x, dy = p.y - origin.y
        let dist = hypot(dx, dy)
        var hover = RingGeometry.index(dx: dx, dy: dy, count: slotCount, deadZone: geometry.inner * 0.9)
        if interaction == .sticky && dist > geometry.outer + 60 { hover = nil }
        if let h = hover, h < model.state.slots.count, model.state.slots[h].isEmpty { hover = nil }
        let centerHover = interaction == .sticky && dist < geometry.inner
        if hover != model.state.hovered {
            model.state.hovered = hover
            if hover != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        if centerHover != model.state.centerHovered { model.state.centerHovered = centerHover }
    }

    // MARK: - Çalıştırma

    private func activate(_ idx: Int) {
        switch mode {
        case .actions(let path):
            let actions = paddedActions(path)
            guard idx < actions.count else { return }
            let a = actions[idx]
            switch a.kind {
            case .empty:
                if interaction == .hold { hide() }
            case .folder:
                mode = .actions(path + [a.id])
                becomeSticky()
                refresh()
            default:
                hide()
                FrontApp.restoreFocus { ActionRunner.run(a) }
            }
        case .clipboard:
            guard let item = shownClip(idx) else {
                if interaction == .hold { hide() }
                return
            }
            hide()
            FrontApp.restoreFocus { Paster.paste(item) }
        }
    }

    private func shownClip(_ idx: Int) -> ClipItem? {
        guard idx < shownClipIDs.count else { return nil }
        let id = shownClipIDs[idx]
        return ClipboardStore.shared.items.first { $0.id == id }
    }

    private func activateCenter() {
        switch mode {
        case .actions(let path):
            switchMode(path.isEmpty ? .clipboard(0) : .actions(Array(path.dropLast())))
        case .clipboard:
            switchMode(.actions([]))
        }
    }

    private func changePage(_ delta: Int) {
        guard case .clipboard(let page) = mode else { return }
        let next = min(max(0, page + delta), clipPages - 1)
        guard next != page else { return }
        switchMode(.clipboard(next))
    }

    // MARK: - Fare ve klavye

    private func installLocalMonitor() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] e in
            guard let self else { return e }
            nonisolated(unsafe) let event = e
            return MainActor.assumeIsolated { self.handle(event) }
        }
    }

    private func handle(_ e: NSEvent) -> NSEvent? {
        guard isVisible else { return e }
        switch e.type {
        case .leftMouseDown:
            let p = NSEvent.mouseLocation
            let dist = hypot(p.x - center.x, p.y - center.y)
            if dist < geometry.inner {
                if interaction == .hold { becomeSticky() }
                activateCenter()
            } else if let h = model.state.hovered {
                activate(h)
            } else if dist > geometry.outer {
                hide()
            }
            return nil
        case .rightMouseDown:
            if mode.isClipboard, let h = model.state.hovered, let item = shownClip(h) {
                ClipboardStore.shared.togglePin(item.id)
                refresh()
                track()
            }
            return nil
        case .scrollWheel:
            scrollAccumulator += e.scrollingDeltaY
            let threshold: CGFloat = e.hasPreciseScrollingDeltas ? 40 : 1
            if abs(scrollAccumulator) >= threshold {
                changePage(scrollAccumulator > 0 ? -1 : 1)
                scrollAccumulator = 0
            }
            return nil
        case .keyDown:
            handleKey(e)
            return nil
        default:
            return e
        }
    }

    private func handleKey(_ e: NSEvent) {
        switch Int(e.keyCode) {
        case 53: // esc
            hide()
        case 48: // tab: pano ↔ halka
            if interaction == .hold { becomeSticky() }
            activateCenter()
        case 36, 76: // return
            if let h = model.state.hovered { activate(h) }
        case 123: changePage(-1)
        case 124: changePage(1)
        case 51, 117: // sil: panodaki öğeyi geçmişten kaldır
            if mode.isClipboard, let h = model.state.hovered, let item = shownClip(h) {
                ClipboardStore.shared.remove(item.id)
                refresh()
                track()
            }
        default:
            if let ch = e.charactersIgnoringModifiers, let n = Int(ch), n >= 1, n <= min(9, slotCount) {
                let idx = n - 1
                if idx < model.state.slots.count, !model.state.slots[idx].isEmpty { activate(idx) }
            }
        }
    }

    // MARK: - Ayar önizlemesi ve anlık görüntü

    func snapshotState(clipboard: Bool, hovered: Int?) -> RingState {
        mode = clipboard ? .clipboard(0) : .actions([])
        refresh()
        var s = model.state
        s.hovered = hovered
        s.showNumbers = true
        return s
    }
}
