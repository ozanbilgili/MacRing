// Uygulama simgesini üretir: swift scripts/make-icon.swift <çıktı-klasörü>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let size: CGFloat = 1024

func render() -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset: CGFloat = 100
    let body = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let squircle = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(calibratedRed: 0.16, green: 0.17, blue: 0.21, alpha: 1),
                        NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.09, alpha: 1)])!
        .draw(in: squircle, angle: -90)

    let c = NSPoint(x: size / 2, y: size / 2)
    let outer: CGFloat = 300, inner: CGFloat = 128, n = 8
    let accent = NSColor(calibratedRed: 0.27, green: 0.56, blue: 1.0, alpha: 1)
    for i in 0..<n {
        let step = 360.0 / Double(n)
        let start = 90 - Double(i) * step - step / 2 + 3.2
        let end = start + step - 6.4
        let p = NSBezierPath()
        p.appendArc(withCenter: c, radius: outer, startAngle: start, endAngle: end)
        p.appendArc(withCenter: c, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        p.close()
        (i == 1 ? accent : NSColor.white.withAlphaComponent(0.14)).setFill()
        p.fill()
    }
    let dot: CGFloat = 84
    NSColor.white.withAlphaComponent(0.9).setFill()
    NSBezierPath(ovalIn: NSRect(x: c.x - dot / 2, y: c.y - dot / 2, width: dot, height: dot)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let png = render().representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("icon_1024.png"))
print("ok")
