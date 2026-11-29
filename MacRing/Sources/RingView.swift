import AppKit
import SwiftUI

struct RingGeometry {
    var diameter: CGFloat

    var outer: CGFloat { diameter / 2 }
    var inner: CGFloat { diameter * 0.19 }
    var mid: CGFloat { (inner + outer) / 2 + diameter * 0.005 }

    /// Açı: 0 = tepe, saat yönünde artar.
    static func angle(index: Int, count: Int) -> Double {
        Double(index) * 2 * .pi / Double(count)
    }

    func point(index: Int, count: Int, radius: CGFloat) -> CGPoint {
        let a = Self.angle(index: index, count: count)
        return CGPoint(x: outer + radius * CGFloat(sin(a)), y: outer - radius * CGFloat(cos(a)))
    }

    /// Yön tabanlı seçim. dx/dy matematik yönünde (y yukarı). Ölü bölgede nil.
    static func index(dx: CGFloat, dy: CGFloat, count: Int, deadZone: CGFloat) -> Int? {
        guard hypot(dx, dy) >= deadZone, count > 0 else { return nil }
        var a = Double(atan2(dx, dy))
        if a < 0 { a += 2 * .pi }
        let step = 2 * Double.pi / Double(count)
        return Int((a + step / 2) / step) % count
    }

    /// SwiftUI yerel koordinatından (y aşağı) dilim indeksi; halkanın dışı ve ortası nil.
    func index(at p: CGPoint, count: Int) -> Int? {
        let dx = p.x - outer, dy = outer - p.y
        guard hypot(dx, dy) <= outer else { return nil }
        return Self.index(dx: dx, dy: dy, count: count, deadZone: inner)
    }

    /// Dilim numarası: dilimin dış kenarında, saat yönündeki köşeye yakın (etiketle çakışmasın).
    func numberPoint(index: Int, count: Int) -> CGPoint {
        let a = Self.angle(index: index, count: count) + (2 * .pi / Double(count)) * 0.34
        let r = outer - 15
        return CGPoint(x: outer + r * CGFloat(sin(a)), y: outer - r * CGFloat(cos(a)))
    }

    func labelWidth(count: Int) -> CGFloat {
        min(diameter * 0.24, 2 * .pi * mid / CGFloat(count) - 10)
    }
}

struct SlotDisplay: Identifiable, Equatable {
    var id: Int
    var title: String = ""
    var subtitle: String = ""
    var symbol: String?
    var image: NSImage?
    var clipText: String?
    var isEmpty = false
    var pinned = false
    var isFolder = false
    var isImage = false

    static func == (a: SlotDisplay, b: SlotDisplay) -> Bool {
        a.id == b.id && a.title == b.title && a.subtitle == b.subtitle && a.symbol == b.symbol
            && a.image === b.image && a.clipText == b.clipText && a.isEmpty == b.isEmpty
            && a.pinned == b.pinned && a.isFolder == b.isFolder && a.isImage == b.isImage
    }

    @MainActor
    static func from(_ a: RingAction, index: Int) -> SlotDisplay {
        var d = SlotDisplay(id: index, title: a.displayTitle, subtitle: a.subtitle)
        switch a.kind {
        case .empty:
            d.isEmpty = true
        case .app where a.symbol == nil:
            d.image = IconCache.appIcon(a.value)
        case .open where a.symbol == nil && (a.value.hasPrefix("/") || a.value.hasPrefix("~")):
            d.image = IconCache.icon(forPath: a.value)
        case .folder:
            d.isFolder = true
        default:
            break
        }
        if d.image == nil && !d.isEmpty { d.symbol = a.symbol ?? a.kind.defaultSymbol }
        return d
    }

    @MainActor
    static func from(_ item: ClipItem, index: Int) -> SlotDisplay {
        var d = SlotDisplay(id: index, pinned: item.pinned)
        d.subtitle = item.date.formatted(.relative(presentation: .named).locale(Locale(identifier: "tr_TR")))
        switch item.kind {
        case .text:
            d.clipText = String(item.preview.prefix(60))
            d.title = item.preview
        case .image:
            d.image = ClipboardStore.shared.thumbnail(for: item)
            d.title = "Görsel"
            d.isImage = d.image != nil
            if d.image == nil { d.symbol = "photo" }
        case .files:
            d.title = item.preview
            if let first = item.fileURLs.first { d.image = IconCache.icon(forPath: first.path) }
            if d.image == nil { d.symbol = "doc" }
        }
        return d
    }
}

enum RingCenter: Equatable {
    case clipboard
    case back(String)
    case actions
}

struct RingState: Equatable {
    var slots: [SlotDisplay] = []
    var hovered: Int?
    var centerHovered = false
    var center: RingCenter = .clipboard
    var isClipboard = false
    var pageText: String?
    var emptyText: String?
    var showNumbers = false
    var profileName: String?
}

@MainActor
final class RingModel: ObservableObject {
    @Published var state = RingState()
}

// MARK: - Görünümler

struct LiveRingView: View {
    @ObservedObject var model: RingModel
    let geometry: RingGeometry

    var body: some View {
        RingContent(state: model.state, geometry: geometry)
    }
}

struct RingContent: View {
    let state: RingState
    let geometry: RingGeometry
    var dropTarget: Int? = nil
    /// Liquid Glass vurgusu. Anlık görüntüde (ImageRenderer cam çizemez) düz dolguya düşer.
    var glass = true

    @Namespace private var glassSpace

    private var count: Int { state.slots.count }

    private var activeIndex: Int? {
        if let d = dropTarget { return d }
        guard let h = state.hovered, h < count, !state.slots[h].isEmpty else { return nil }
        return h
    }

    var body: some View {
        let g = geometry
        let centerSize = (g.inner - 3) * 2
        ZStack {
            // Dilim ayraçları: cam zemini kapatmadan bölümleri belli eden ince çizgiler.
            RingDividers(count: count, inner: g.inner + 6, outer: g.outer - 8)
                .stroke(Color.primary.opacity(0.13), style: StrokeStyle(lineWidth: 1, lineCap: .round))

            if glass {
                GlassEffectContainer(spacing: 0) {
                    ZStack {
                        if let h = activeIndex {
                            Rectangle().fill(Color.white.opacity(0.0001))
                                .glassEffect(.regular.tint(Color.accentColor.opacity(0.55)).interactive(),
                                             in: Wedge(index: h, count: count, inner: g.inner + 5, outer: g.outer - 6, gap: 6))
                                .glassEffectID(h, in: glassSpace)
                        }
                        Rectangle().fill(Color.white.opacity(0.0001))
                            .frame(width: centerSize, height: centerSize)
                            .glassEffect(state.centerHovered ? .regular.tint(Color.accentColor.opacity(0.35)).interactive()
                                                             : .regular.interactive(),
                                         in: Circle())
                    }
                    .frame(width: g.diameter, height: g.diameter)
                }
            } else {
                if let h = activeIndex {
                    Wedge(index: h, count: count, inner: g.inner + 5, outer: g.outer - 6, gap: 6)
                        .fill(Color.accentColor.opacity(0.85))
                }
                Circle()
                    .fill(Color.primary.opacity(state.centerHovered ? 0.16 : 0.08))
                    .frame(width: centerSize, height: centerSize)
            }

            ForEach(state.slots) { slot in
                let active = activeIndex == slot.id
                SlotLabel(slot: slot, active: active, width: g.labelWidth(count: count), compact: count > 8)
                    .position(g.point(index: slot.id, count: count, radius: g.mid))
                if state.showNumbers && slot.id < 9 && !slot.isEmpty {
                    Text("\(slot.id + 1)")
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(active ? Color.white.opacity(0.85) : Color.secondary.opacity(0.8))
                        .position(g.numberPoint(index: slot.id, count: count))
                }
            }

            CenterLabel(state: state, size: (g.inner - 8) * 2)
                .frame(width: (g.inner - 8) * 2, height: (g.inner - 8) * 2)
        }
        .frame(width: g.diameter, height: g.diameter)
        .animation(.spring(response: 0.24, dampingFraction: 0.8), value: activeIndex)
        .animation(.easeOut(duration: 0.12), value: state.centerHovered)
    }
}

/// Dilim sınırlarında iç halkadan dış halkaya uzanan çizgiler.
struct RingDividers: Shape {
    var count: Int
    var inner: CGFloat
    var outer: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let step = 2 * Double.pi / Double(max(count, 1))
        var p = Path()
        for i in 0..<count {
            let a = Double(i) * step + step / 2
            p.move(to: CGPoint(x: c.x + inner * CGFloat(sin(a)), y: c.y - inner * CGFloat(cos(a))))
            p.addLine(to: CGPoint(x: c.x + outer * CGFloat(sin(a)), y: c.y - outer * CGFloat(cos(a))))
        }
        return p
    }
}

struct Wedge: Shape {
    var index: Int
    var count: Int
    var inner: CGFloat
    var outer: CGFloat
    /// Dilimler arası boşluk (pt), her yarıçapta aynı genişlikte.
    var gap: CGFloat

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let step = 2 * Double.pi / Double(count)
        let mid = Double(index) * step
        func pt(_ a: Double, _ r: CGFloat) -> CGPoint {
            CGPoint(x: c.x + r * CGFloat(sin(a)), y: c.y - r * CGFloat(cos(a)))
        }
        let outerHalf = step / 2 - Double(gap / 2 / outer)
        let innerHalf = step / 2 - Double(gap / 2 / inner)
        let segs = 28
        var p = Path()
        for i in 0...segs {
            let a = mid - outerHalf + 2 * outerHalf * Double(i) / Double(segs)
            if i == 0 { p.move(to: pt(a, outer)) } else { p.addLine(to: pt(a, outer)) }
        }
        for i in stride(from: segs, through: 0, by: -1) {
            let a = mid - innerHalf + 2 * innerHalf * Double(i) / Double(segs)
            p.addLine(to: pt(a, inner))
        }
        p.closeSubpath()
        return p
    }
}

struct SlotLabel: View {
    let slot: SlotDisplay
    let active: Bool
    let width: CGFloat
    let compact: Bool

    var body: some View {
        VStack(spacing: 4) {
            if slot.isEmpty {
                Circle().fill(Color.secondary.opacity(0.35)).frame(width: 4, height: 4)
            } else if let text = slot.clipText {
                Text(text)
                    .font(.system(size: compact ? 8.5 : 9.5, weight: .medium))
                    .lineLimit(compact ? 3 : 4)
                    .multilineTextAlignment(.center)
                    .frame(width: width)
            } else {
                icon
                if !compact || active {
                    Text(slot.title)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .truncationMode(.tail)
                        .frame(maxWidth: width)
                }
            }
        }
        .foregroundStyle(active ? Color.white : Color.primary)
        .scaleEffect(active ? 1.1 : 1)
        .overlay(alignment: .topTrailing) {
            if slot.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(active ? Color.white : Color.orange)
                    .offset(x: 6, y: -6)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if let img = slot.image {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: slot.isImage ? 40 : 28, height: slot.isImage ? 34 : 28)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else if let s = slot.symbol {
            Image(systemName: NSImage(systemSymbolName: s, accessibilityDescription: nil) == nil ? "questionmark.square.dashed" : s)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 28, height: 26)
                .overlay(alignment: .bottomTrailing) {
                    if slot.isFolder {
                        Image(systemName: "chevron.right.circle.fill")
                            .font(.system(size: 8))
                            .offset(x: 4, y: 2)
                    }
                }
        }
    }
}

struct CenterLabel: View {
    let state: RingState
    let size: CGFloat

    var body: some View {
        Group {
            if let h = state.hovered, h < state.slots.count, !state.slots[h].isEmpty {
                hoveredContent(state.slots[h])
            } else {
                idleContent
            }
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private func hoveredContent(_ s: SlotDisplay) -> some View {
        if state.isClipboard {
            VStack(spacing: 3) {
                if let img = s.image, s.isImage {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: size * 0.82, maxHeight: size * 0.58)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else {
                    Text(s.title)
                        .font(.system(size: 9.5))
                        .lineLimit(5)
                        .frame(maxWidth: size * 0.92)
                }
                Text(s.subtitle).font(.system(size: 8.5)).foregroundStyle(.secondary).lineLimit(1)
            }
        } else {
            VStack(spacing: 3) {
                Text(s.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if !s.subtitle.isEmpty {
                    Text(s.subtitle)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: size * 0.92)
        }
    }

    @ViewBuilder private var idleContent: some View {
        VStack(spacing: 3) {
            switch state.center {
            case .clipboard:
                Image(systemName: "list.clipboard").font(.system(size: 18, weight: .medium))
                Text("Pano").font(.system(size: 10.5, weight: .semibold))
            case .back(let name):
                Image(systemName: "chevron.backward.circle").font(.system(size: 18, weight: .medium))
                Text(name.isEmpty ? "Geri" : name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            case .actions:
                Image(systemName: "circle.circle").font(.system(size: 18, weight: .medium))
                Text("Halka").font(.system(size: 10.5, weight: .semibold))
            }
            if let name = state.profileName, state.center == .clipboard {
                Text(name)
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let e = state.emptyText {
                Text(e).font(.system(size: 8.5)).foregroundStyle(.secondary)
            } else if let p = state.pageText {
                Text(p).font(.system(size: 8.5, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(state.centerHovered ? Color.accentColor : Color.primary)
        .frame(maxWidth: size * 0.92)
    }
}
