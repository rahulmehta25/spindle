import AppKit

/// Draws the record (vinyl, grooves, label art, spindle hole) into one bitmap.
///
/// The record is drawn once per track and size, then spun as a single Core
/// Animation layer, so each frame costs one transform instead of a redraw.
enum RecordRenderer {
    /// Label radius as a fraction of the record radius. The album art is the label.
    static let labelFraction: CGFloat = 0.40
    static let runOutFraction: CGFloat = 0.455

    static func makeImage(diameterPixels: Int, artwork: NSImage?) -> CGImage? {
        let size = max(diameterPixels, 16)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        let s = CGFloat(size)
        let r = s / 2
        let c = CGPoint(x: r, y: r)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high

        func circle(_ radius: CGFloat) -> CGRect {
            CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
        }

        // Vinyl body.
        ctx.setFillColor(CGColor(srgbRed: 0.055, green: 0.055, blue: 0.06, alpha: 1))
        ctx.fillEllipse(in: circle(r))

        // Grooves: fine concentric rings with slightly varying brightness, which
        // reads as texture once the sheen sits on top.
        var random = SplitMix64(seed: 0x5EED)
        let pitch = max(1, r / 230)
        ctx.setLineWidth(max(0.5, pitch * 0.45))
        var radius = r * runOutFraction
        while radius < r * 0.975 {
            let alpha = 0.02 + random.nextUnit() * 0.05
            ctx.setStrokeColor(CGColor(gray: 1, alpha: alpha))
            ctx.strokeEllipse(in: circle(radius))
            radius += pitch
        }

        // Gaps between tracks are smoother, so they look darker and glossier.
        for fraction: CGFloat in [0.57, 0.68, 0.79, 0.885] {
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.7))
            ctx.setLineWidth(pitch * 2.4)
            ctx.strokeEllipse(in: circle(r * fraction))
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.05))
            ctx.setLineWidth(max(0.5, pitch * 0.6))
            ctx.strokeEllipse(in: circle(r * fraction + pitch * 1.4))
        }

        // Raised rim.
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10))
        ctx.setLineWidth(pitch * 1.6)
        ctx.strokeEllipse(in: circle(r - pitch * 1.2))

        // Smooth run-out area around the label.
        ctx.setFillColor(CGColor(srgbRed: 0.045, green: 0.045, blue: 0.05, alpha: 1))
        ctx.fillEllipse(in: circle(r * runOutFraction))

        // Label: the album art, cropped to a circle.
        let labelRadius = r * labelFraction
        let labelRect = circle(labelRadius)
        ctx.saveGState()
        ctx.addEllipse(in: labelRect)
        ctx.clip()
        if let art = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let aspect = CGFloat(art.width) / CGFloat(max(art.height, 1))
            var drawRect = labelRect
            if aspect > 1 {
                drawRect.size.width = labelRect.height * aspect
                drawRect.origin.x = c.x - drawRect.width / 2
            } else if aspect < 1 {
                drawRect.size.height = labelRect.width / aspect
                drawRect.origin.y = c.y - drawRect.height / 2
            }
            ctx.draw(art, in: drawRect)
        } else {
            drawPlaceholderLabel(in: ctx, center: c, radius: labelRadius)
        }
        ctx.restoreGState()

        // Label edge and spindle hole.
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.4))
        ctx.setLineWidth(pitch * 1.2)
        ctx.strokeEllipse(in: labelRect)

        let hole = r * 0.03
        ctx.setFillColor(CGColor(srgbRed: 0.82, green: 0.82, blue: 0.85, alpha: 1))
        ctx.fillEllipse(in: circle(hole))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.35))
        ctx.setLineWidth(max(0.5, pitch * 0.8))
        ctx.strokeEllipse(in: circle(hole))

        return ctx.makeImage()
    }

    /// A plain pressing label for when there is no artwork.
    private static func drawPlaceholderLabel(in ctx: CGContext, center c: CGPoint, radius: CGFloat) {
        let colors = [
            CGColor(srgbRed: 0.86, green: 0.30, blue: 0.22, alpha: 1),
            CGColor(srgbRed: 0.62, green: 0.16, blue: 0.13, alpha: 1),
        ] as CFArray
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
            ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: radius, options: [])
        }
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        ctx.setLineWidth(max(0.5, radius / 90))
        for fraction: CGFloat in [0.82, 0.62] {
            let rr = radius * fraction
            ctx.strokeEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
        }
    }
}

/// Deterministic noise so the groove pattern is identical on every render.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func nextUnit() -> CGFloat {
        CGFloat(next() >> 11) / CGFloat(1 << 53)
    }
}
