#!/usr/bin/env swift
// Generate Voice Station's macOS AppIcon.icns aligned with AI Station Alpha:
// flat white Drop mark with cobalt acoustic bars on AI Station Alpha's solid #174BFF tile.
// Usage: swift app/scripts/make_icon.swift [output.icns]
import AppKit
import CoreGraphics
import Foundation

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "app/Resources/AppIcon.icns"

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
    CGColor(
        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        components: [
            CGFloat((hex >> 16) & 0xFF) / 255.0,
            CGFloat((hex >> 8) & 0xFF) / 255.0,
            CGFloat(hex & 0xFF) / 255.0,
            alpha,
        ]
    )!
}

func drawIcon(size px: Int) -> NSBitmapImageRep {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext

    // Flip to top-left origin so DropShape coordinates match SwiftUI directly.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)

    // Matching AI Station Alpha's `scripts/make-icon.mjs` plate geometry:
    // inset 100 / 1024, corner radius 182 / 1024, solid #174BFF cobalt tile.
    let inset = s * (100.0 / 1024.0)
    let plate = s - 2 * inset
    let box = CGRect(x: inset, y: inset, width: plate, height: plate)
    let radius = s * (182.0 / 1024.0)
    let squircle = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.addPath(squircle)
    ctx.setFillColor(color(0x174BFF))
    ctx.fillPath()

    // Official Voice Station DropShape geometry (28x28 box: tip (3,3), tangent (18.43,7.34), circle (16,16) r=9).
    let dropBoxSize = plate * 0.68
    let dropOrigin = CGPoint(
        x: box.midX - dropBoxSize * 0.50,
        y: box.midY - dropBoxSize * 0.50
    )
    let k = dropBoxSize / 28.0
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: dropOrigin.x + x * k, y: dropOrigin.y + y * k)
    }

    let dropPath = CGMutablePath()
    dropPath.move(to: pt(3, 3))
    dropPath.addLine(to: pt(18.43, 7.34))
    let c = pt(16, 16)
    let a0 = atan2(7.34 - 16.0, 18.43 - 16.0)
    let a1 = atan2(18.43 - 16.0, 7.34 - 16.0)
    dropPath.addArc(center: c, radius: 9.0 * k, startAngle: a0, endAngle: a1, clockwise: false)
    dropPath.closeSubpath()

    ctx.addPath(dropPath)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fillPath()

    // Three clean cobalt voice bars centred in the Drop's circle (16, 16).
    ctx.setStrokeColor(color(0x174BFF))
    ctx.setLineWidth(max(1.0, 2.0 * k))
    ctx.setLineCap(.round)
    let bars: [(CGFloat, CGFloat, CGFloat)] = [
        (13.0, 13.5, 18.5),
        (16.0, 11.2, 20.8),
        (19.0, 13.5, 18.5),
    ]
    for (x, y0, y1) in bars {
        ctx.beginPath()
        ctx.move(to: pt(x, y0))
        ctx.addLine(to: pt(x, y1))
        ctx.strokePath()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fm = FileManager.default
let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Voice Station-\(ProcessInfo.processInfo.processIdentifier).iconset")
try? fm.removeItem(at: tmpDir)
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [16, 32, 128, 256, 512].flatMap { pt in
    [1, 2].map { scale in ("icon_\(pt)x\(pt)\(scale == 2 ? "@" + "2x" : "").png", pt * scale) }
}

for (name, px) in specs {
    let rep = drawIcon(size: px)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: tmpDir.appendingPathComponent(name))
}

let outURL = URL(fileURLWithPath: outPath)
try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpDir.path, "-o", outURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}

if let preview = ProcessInfo.processInfo.environment["VOICE_STATION_ICON_PREVIEW"], !preview.isEmpty {
    try? fm.removeItem(atPath: preview)
    try fm.copyItem(at: tmpDir.appendingPathComponent("icon_512x512.png"), to: URL(fileURLWithPath: preview))
}

try? fm.removeItem(at: tmpDir)
print("wrote \(outURL.path)")
