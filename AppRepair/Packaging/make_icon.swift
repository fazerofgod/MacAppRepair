#!/usr/bin/env swift
// Génère AppIcon.iconset (+ AppIcon.icns via iconutil) : bouclier + coche sur dégradé bleu→indigo.
// Usage : swift make_icon.swift [dossier_de_sortie]
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let iconset = outDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func draw(size s: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let k = s / 1024
    // Carré arrondi (marges macOS ~10 %), ombre légère.
    let rect = NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
    let body = NSBezierPath(roundedRect: rect, xRadius: 185 * k, yRadius: 185 * k)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * k)
    shadow.shadowBlurRadius = 24 * k
    shadow.set()
    NSColor.black.setFill(); body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.55, blue: 1.0, alpha: 1),
               ending: NSColor(calibratedRed: 0.36, green: 0.22, blue: 0.85, alpha: 1))!.draw(in: body, angle: -60)

    // Bouclier blanc.
    let cx = 512 * k
    let shield = NSBezierPath()
    shield.move(to: NSPoint(x: cx, y: 800 * k))
    shield.curve(to: NSPoint(x: cx + 210 * k, y: 730 * k), controlPoint1: NSPoint(x: cx + 80 * k, y: 760 * k), controlPoint2: NSPoint(x: cx + 150 * k, y: 735 * k))
    shield.line(to: NSPoint(x: cx + 210 * k, y: 540 * k))
    shield.curve(to: NSPoint(x: cx, y: 230 * k), controlPoint1: NSPoint(x: cx + 210 * k, y: 390 * k), controlPoint2: NSPoint(x: cx + 110 * k, y: 290 * k))
    shield.curve(to: NSPoint(x: cx - 210 * k, y: 540 * k), controlPoint1: NSPoint(x: cx - 110 * k, y: 290 * k), controlPoint2: NSPoint(x: cx - 210 * k, y: 390 * k))
    shield.line(to: NSPoint(x: cx - 210 * k, y: 730 * k))
    shield.curve(to: NSPoint(x: cx, y: 800 * k), controlPoint1: NSPoint(x: cx - 150 * k, y: 735 * k), controlPoint2: NSPoint(x: cx - 80 * k, y: 760 * k))
    shield.close()
    NSColor.white.withAlphaComponent(0.96).setFill(); shield.fill()

    // Coche.
    let check = NSBezierPath()
    check.move(to: NSPoint(x: cx - 100 * k, y: 510 * k))
    check.line(to: NSPoint(x: cx - 25 * k, y: 435 * k))
    check.line(to: NSPoint(x: cx + 110 * k, y: 595 * k))
    check.lineWidth = 50 * k; check.lineCapStyle = .round; check.lineJoinStyle = .round
    NSColor(calibratedRed: 0.26, green: 0.38, blue: 0.95, alpha: 1).setStroke(); check.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let png = draw(size: CGFloat(px)).representation(using: .png, properties: [:])!
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try png.write(to: iconset.appendingPathComponent(name))
    }
}

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("AppIcon.icns").path]
try p.run(); p.waitUntilExit()
exit(p.terminationStatus)
