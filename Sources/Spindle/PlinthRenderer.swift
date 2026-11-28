import AppKit

/// Draws the plinth's top surface: lacquered black, matte white, or walnut.
enum PlinthRenderer {
    static func edgeColors(for theme: Settings.Theme) -> [NSColor] {
        switch theme {
        case .dark:
            [NSColor(white: 0.10, alpha: 1), NSColor(white: 0.03, alpha: 1)]
        case .light:
            [NSColor(white: 0.80, alpha: 1), NSColor(white: 0.62, alpha: 1)]
        case .walnut:
            [NSColor(srgbRed: 0.27, green: 0.16, blue: 0.09, alpha: 1),
             NSColor(srgbRed: 0.15, green: 0.08, blue: 0.04, alpha: 1)]
        }
    }

    static func makeImage(width: Int, height: Int, cornerRadius: CGFloat, theme: Settings.Theme) -> CGImage? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let shape = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ctx.addPath(shape)
        ctx.clip()

        let (top, bottom): (CGColor, CGColor) = switch theme {
        case .dark:
            (CGColor(srgbRed: 0.15, green: 0.15, blue: 0.16, alpha: 1), CGColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1))
        case .light:
            (CGColor(srgbRed: 0.97, green: 0.96, blue: 0.94, alpha: 1), CGColor(srgbRed: 0.86, green: 0.85, blue: 0.83, alpha: 1))
        case .walnut:
            (CGColor(srgbRed: 0.44, green: 0.27, blue: 0.15, alpha: 1), CGColor(srgbRed: 0.28, green: 0.16, blue: 0.08, alpha: 1))
        }
        if let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.height), end: .zero, options: [])
        }

        if theme == .walnut { drawGrain(in: ctx, rect: rect) }

        // Satin reflection across the back half, as if lit from above.
        if let gloss = CGGradient(colorsSpace: space, colors: [
            CGColor(gray: 1, alpha: theme == .light ? 0.25 : 0.07), CGColor(gray: 1, alpha: 0),
        ] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: rect.height),
                                   end: CGPoint(x: rect.width * 0.25, y: rect.height * 0.45), options: [])
        }

        // Bevel: a bright line along the back edge, a dark one at the front.
        let line = max(1, CGFloat(height) / 300)
        ctx.addPath(shape)
        ctx.setLineWidth(line * 2)
        ctx.setStrokeColor(CGColor(gray: theme == .light ? 0 : 1, alpha: theme == .light ? 0.08 : 0.10))
        ctx.strokePath()
        return ctx.makeImage()
    }

    /// Long, gently wavering grain lines with knots of darker figure.
    private static func drawGrain(in ctx: CGContext, rect: CGRect) {
        var random = SplitMix64(seed: 0xA1DE)
        let lines = Int(rect.height / max(2, rect.height / 140))
        for i in 0..<lines {
            let baseY = rect.height * CGFloat(i) / CGFloat(lines) + random.nextUnit() * 4
            let amplitude = 2 + random.nextUnit() * rect.height * 0.012
            let wavelength = rect.width * (0.35 + random.nextUnit() * 0.6)
            let phase = random.nextUnit() * .pi * 2
            let path = CGMutablePath()
            var x: CGFloat = 0
            path.move(to: CGPoint(x: 0, y: baseY + amplitude * sin(phase)))
            while x <= rect.width {
                x += 6
                let y = baseY + amplitude * sin(phase + x / wavelength * 2 * .pi)
                    + amplitude * 0.3 * sin(x / (wavelength * 0.23))
                path.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addPath(path)
            let dark = random.nextUnit() > 0.35
            ctx.setStrokeColor(dark
                ? CGColor(srgbRed: 0.14, green: 0.07, blue: 0.03, alpha: 0.10 + random.nextUnit() * 0.22)
                : CGColor(srgbRed: 0.85, green: 0.62, blue: 0.40, alpha: 0.05 + random.nextUnit() * 0.08))
            ctx.setLineWidth(0.6 + random.nextUnit() * 2.4)
            ctx.strokePath()
        }
    }
}
