#!/usr/bin/env swift
// Generate a transparent Halo with the same geometry as Theme.Buddy.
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

    // The full mark occupies 83% of the icon. Keep the centre open at
    // every native resolution and leave space for the soft cursor shadow.
    let scale = s * 0.94 / 28
    func circle(_ diameter: CGFloat) -> CGRect {
        let d = diameter * scale
        return CGRect(x: (s - d) / 2, y: (s - d) / 2, width: d, height: d)
    }
    ctx.setShadow(offset: CGSize(width: 0, height: -0.5 * scale), blur: 1.65 * scale,
                  color: color(0x061535, alpha: 0.32))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    for (ink, stroke, dot) in [(color(0xFFFFFF), 4.65, 7.0), (color(0x174BFF), 2.25, 4.6)] {
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(stroke * scale)
        ctx.strokeEllipse(in: circle(20.2))
        ctx.setFillColor(ink)
        ctx.fillEllipse(in: circle(dot))
    }
    ctx.endTransparencyLayer()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fm = FileManager.default
let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Voice Station-\(ProcessInfo.processInfo.processIdentifier).iconset")
try? fm.removeItem(at: tmpDir)
try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmpDir) }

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
    throw CocoaError(.fileWriteUnknown)
}

if let preview = ProcessInfo.processInfo.environment["VOICE_STATION_ICON_PREVIEW"], !preview.isEmpty {
    try? fm.removeItem(atPath: preview)
    try fm.copyItem(at: tmpDir.appendingPathComponent("icon_512x512.png"), to: URL(fileURLWithPath: preview))
}

print("wrote \(outURL.path)")
