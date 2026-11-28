// Renders Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil))
    ctx.clip()
    NSGradient(colors: [NSColor(white: 0.17, alpha: 1), NSColor(white: 0.07, alpha: 1)])?.draw(in: tile, angle: -90)

    let c = CGPoint(x: 470, y: 500), r: CGFloat = 300
    func disc(_ radius: CGFloat) -> CGRect { CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2) }
    ctx.setFillColor(NSColor(white: 0.04, alpha: 1).cgColor)
    ctx.fillEllipse(in: disc(r))
    ctx.setLineWidth(2)
    var radius = r * 0.47
    while radius < r * 0.97 {
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.06).cgColor)
        ctx.strokeEllipse(in: disc(radius))
        radius += 9
    }
    ctx.saveGState()
    ctx.addEllipse(in: disc(r * 0.4)); ctx.clip()
    NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.55, blue: 0.25, alpha: 1),
                        NSColor(srgbRed: 0.85, green: 0.22, blue: 0.45, alpha: 1)])?.draw(in: disc(r * 0.4), angle: -60)
    ctx.restoreGState()
    ctx.setFillColor(NSColor(white: 0.85, alpha: 1).cgColor)
    ctx.fillEllipse(in: disc(12))

    // Tonearm
    let pivot = CGPoint(x: 800, y: 760)
    ctx.setFillColor(NSColor(white: 0.25, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: pivot.x - 48, y: pivot.y - 48, width: 96, height: 96))
    ctx.setStrokeColor(NSColor(white: 0.82, alpha: 1).cgColor)
    ctx.setLineWidth(18); ctx.setLineCap(.round)
    ctx.move(to: pivot); ctx.addLine(to: CGPoint(x: 640, y: 330)); ctx.strokePath()
    ctx.setFillColor(NSColor(white: 0.82, alpha: 1).cgColor)
    ctx.fillEllipse(in: CGRect(x: pivot.x - 22, y: pivot.y - 22, width: 44, height: 44))
    ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 612, y: 290, width: 48, height: 64))
    return true
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for px in [16, 32, 64, 128, 256, 512, 1024] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    let names: [Int: [String]] = [16: ["16x16"], 32: ["16x16@2x", "32x32"], 64: ["32x32@2x"],
                                  128: ["128x128"], 256: ["128x128@2x", "256x256"],
                                  512: ["256x256@2x", "512x512"], 1024: ["512x512@2x"]]
    for name in names[px]! { try data.write(to: iconset.appendingPathComponent("icon_\(name).png")) }
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try task.run(); task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
