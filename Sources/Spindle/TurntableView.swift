import AppKit
import QuartzCore
import SpindleCore

/// The turntable, built from Core Animation layers.
///
/// Only two things move: the record layer (rotated each display-link frame by
/// `SpinPhysics`) and the tonearm (animated between rest and the groove that
/// matches the track position). The display link pauses whenever the record is
/// at rest, so an idle widget does no per-frame work.
@MainActor
final class TurntableView: NSView {
    struct Style: Equatable {
        var theme: Settings.Theme = .dark
        var showTonearm = true
        var showPlinth = true
        var rpm: Double = 100.0 / 3.0

        var layout: TurntableLayout { TurntableLayout(showTonearm: showTonearm, showPlinth: showPlinth) }
    }

    var style = Style() {
        didSet {
            guard style != oldValue else { return }
            applyColors()
            needsLayout = true
        }
    }

    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    // Layers, back to front.
    private let plinthLayer = CAGradientLayer()
    private let platterLayer = CALayer()
    private let recordShadowLayer = CALayer()
    private let recordLayer = CALayer()
    private let sheenLayer = CAGradientLayer()
    private let sheenMask = CAShapeLayer()
    private let restPostLayer = CALayer()
    private let pivotBaseLayer = CALayer()
    private let armLayer = CALayer()
    private let tubeLayer = CAShapeLayer()
    private let counterweightLayer = CAShapeLayer()
    private let headshellLayer = CAShapeLayer()
    private let pivotCapLayer = CALayer()

    private let geometry = TonearmGeometry()
    private var physics = SpinPhysics()
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval?
    private var armTimer: Timer?

    private var nowPlaying: NowPlaying?
    private var artwork: NSImage?
    private var isPlaying = false
    private var renderedDiameter = 0
    private var renderedArtwork: NSImage?
    private var recordRadius: CGFloat = 0

    private var mouseDownEvent: NSEvent?
    private var didDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        buildLayers()
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Public

    func update(nowPlaying: NowPlaying?, artwork: NSImage?) {
        self.nowPlaying = nowPlaying
        if artwork !== self.artwork {
            self.artwork = artwork
            renderRecordIfNeeded()
        }

        let playing = nowPlaying?.isPlaying ?? false
        if playing != isPlaying {
            isPlaying = playing
            if playing { startSpinning() }
            setArmTimer(running: playing)
            moveArm(duration: 0.9, timing: .easeInEaseOut)
        } else if playing {
            moveArm(duration: 1.0, timing: .linear)
        }
    }

    // MARK: - Layer setup

    private func buildLayers() {
        guard let root = layer else { return }
        let all: [CALayer] = [
            plinthLayer, platterLayer, recordShadowLayer, recordLayer, sheenLayer,
            restPostLayer, pivotBaseLayer, armLayer, pivotCapLayer,
        ]
        all.forEach(root.addSublayer)
        [tubeLayer, counterweightLayer, headshellLayer].forEach(armLayer.addSublayer)

        recordLayer.contentsGravity = .resize
        recordLayer.minificationFilter = .trilinear
        recordLayer.magnificationFilter = .linear

        recordShadowLayer.backgroundColor = NSColor.black.cgColor
        recordShadowLayer.shadowColor = NSColor.black.cgColor
        recordShadowLayer.shadowOpacity = 0.5

        sheenLayer.type = .conic
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 1)
        sheenLayer.colors = [
            NSColor.clear, NSColor.white.withAlphaComponent(0.09), NSColor.clear, NSColor.clear,
            NSColor.white.withAlphaComponent(0.06), NSColor.clear, NSColor.clear,
        ].map(\.cgColor)
        sheenLayer.locations = [0, 0.07, 0.17, 0.5, 0.57, 0.67, 1]
        sheenMask.fillRule = .evenOdd
        sheenLayer.mask = sheenMask

        plinthLayer.borderWidth = 1
        tubeLayer.lineWidth = 0.5
        headshellLayer.lineWidth = 0.5
    }

    private func applyColors() {
        let dark = style.theme == .dark
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plinthLayer.colors = dark
            ? [NSColor(srgbRed: 0.14, green: 0.14, blue: 0.15, alpha: 1).cgColor,
               NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1).cgColor]
            : [NSColor(srgbRed: 0.96, green: 0.95, blue: 0.93, alpha: 1).cgColor,
               NSColor(srgbRed: 0.86, green: 0.85, blue: 0.83, alpha: 1).cgColor]
        plinthLayer.borderColor = dark
            ? NSColor.white.withAlphaComponent(0.07).cgColor
            : NSColor.black.withAlphaComponent(0.08).cgColor
        platterLayer.backgroundColor = dark
            ? NSColor(srgbRed: 0.19, green: 0.19, blue: 0.2, alpha: 1).cgColor
            : NSColor(srgbRed: 0.72, green: 0.72, blue: 0.74, alpha: 1).cgColor

        let metal = NSColor(srgbRed: 0.80, green: 0.81, blue: 0.83, alpha: 1).cgColor
        let metalEdge = NSColor(srgbRed: 0.42, green: 0.42, blue: 0.45, alpha: 1).cgColor
        let charcoal = NSColor(srgbRed: 0.17, green: 0.17, blue: 0.18, alpha: 1).cgColor
        pivotBaseLayer.backgroundColor = dark
            ? NSColor(srgbRed: 0.24, green: 0.24, blue: 0.26, alpha: 1).cgColor
            : NSColor(srgbRed: 0.78, green: 0.78, blue: 0.80, alpha: 1).cgColor
        pivotBaseLayer.borderColor = NSColor.black.withAlphaComponent(0.3).cgColor
        pivotBaseLayer.borderWidth = 1
        pivotCapLayer.backgroundColor = metal
        pivotCapLayer.borderColor = metalEdge
        pivotCapLayer.borderWidth = 0.5
        restPostLayer.backgroundColor = charcoal
        tubeLayer.fillColor = metal
        tubeLayer.strokeColor = metalEdge
        counterweightLayer.fillColor = charcoal
        counterweightLayer.strokeColor = metalEdge
        headshellLayer.fillColor = charcoal
        headshellLayer.strokeColor = metalEdge
        CATransaction.commit()
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        let layout = style.layout
        let w = Double(bounds.width), h = Double(bounds.height)
        let r = CGFloat(layout.recordRadius(fittingWidth: w, height: h))
        let centre = layout.recordCenter(fittingWidth: w, height: h)
        let c = CGPoint(x: centre.x, y: centre.y)
        recordRadius = r
        guard r > 1 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let boxW = CGFloat(layout.widthUnits) * r, boxH = CGFloat(layout.heightUnits) * r
        plinthLayer.frame = CGRect(x: c.x - CGFloat(layout.paddingUnits + 1) * r,
                                   y: c.y - CGFloat(layout.paddingUnits + 1) * r,
                                   width: boxW, height: boxH)
        plinthLayer.cornerRadius = r * 0.09
        plinthLayer.isHidden = !style.showPlinth

        let platterR = r * 1.035
        platterLayer.frame = square(c, platterR)
        platterLayer.cornerRadius = platterR
        platterLayer.isHidden = !style.showPlinth

        recordShadowLayer.frame = square(c, r)
        recordShadowLayer.cornerRadius = r
        recordShadowLayer.shadowRadius = r * 0.035
        recordShadowLayer.shadowOffset = CGSize(width: 0, height: -r * 0.015)
        recordShadowLayer.shadowPath = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r), transform: nil)

        recordLayer.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
        recordLayer.position = c

        sheenLayer.frame = square(c, r)
        let ring = CGMutablePath()
        ring.addEllipse(in: CGRect(x: r * 0.015, y: r * 0.015, width: r * 1.97, height: r * 1.97))
        let label = r * RecordRenderer.labelFraction
        ring.addEllipse(in: CGRect(x: r - label, y: r - label, width: label * 2, height: label * 2))
        sheenMask.frame = sheenLayer.bounds
        sheenMask.path = ring

        layoutTonearm(center: c, radius: r)
        CATransaction.commit()

        renderRecordIfNeeded()
        moveArm(duration: 0, timing: .linear)
    }

    private func layoutTonearm(center c: CGPoint, radius r: CGFloat) {
        let hidden = !style.showTonearm
        [restPostLayer, pivotBaseLayer, armLayer, pivotCapLayer].forEach { $0.isHidden = hidden }

        let pivot = CGPoint(x: c.x + CGFloat(geometry.pivotX) * r, y: c.y + CGFloat(geometry.pivotY) * r)
        let length = CGFloat(geometry.armLength) * r

        pivotBaseLayer.frame = square(pivot, r * 0.15)
        pivotBaseLayer.cornerRadius = r * 0.15
        pivotCapLayer.frame = square(pivot, r * 0.065)
        pivotCapLayer.cornerRadius = r * 0.065

        let rest = geometry.restAngle
        let along = 0.7 * length
        let post = CGPoint(x: pivot.x + along * CGFloat(sin(rest)), y: pivot.y - along * CGFloat(cos(rest)))
        restPostLayer.frame = square(post, r * 0.038)
        restPostLayer.cornerRadius = r * 0.038

        // Arm coordinates: pivot at the origin, the arm hanging down -y.
        let armBounds = CGRect(x: -0.2 * r, y: -(length + 0.15 * r), width: 0.4 * r, height: length + 0.5 * r)
        armLayer.setAffineTransform(.identity)
        armLayer.bounds = armBounds
        armLayer.anchorPoint = CGPoint(x: -armBounds.minX / armBounds.width, y: -armBounds.minY / armBounds.height)
        armLayer.position = pivot

        for shape in [tubeLayer, counterweightLayer, headshellLayer] {
            shape.bounds = armBounds
            shape.position = CGPoint(x: armBounds.midX, y: armBounds.midY)
        }

        let tubeWidth = max(2, r * 0.034)
        tubeLayer.path = CGPath(
            roundedRect: CGRect(x: -tubeWidth / 2, y: -length + 0.08 * r, width: tubeWidth, height: length + 0.14 * r),
            cornerWidth: tubeWidth / 2, cornerHeight: tubeWidth / 2, transform: nil)

        counterweightLayer.path = CGPath(
            roundedRect: CGRect(x: -0.06 * r, y: 0.12 * r, width: 0.12 * r, height: 0.17 * r),
            cornerWidth: 0.025 * r, cornerHeight: 0.025 * r, transform: nil)

        let head = CGMutablePath()
        head.move(to: CGPoint(x: -0.035 * r, y: -length + 0.13 * r))
        head.addLine(to: CGPoint(x: 0.04 * r, y: -length + 0.11 * r))
        head.addLine(to: CGPoint(x: 0.05 * r, y: -length - 0.04 * r))
        head.addLine(to: CGPoint(x: -0.028 * r, y: -length - 0.02 * r))
        head.closeSubpath()
        headshellLayer.path = head
    }

    private func square(_ centre: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderedDiameter = 0
        renderRecordIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link = nil
        if window != nil, isPlaying || !physics.isAtRest { startSpinning() }
    }

    private func renderRecordIfNeeded() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let diameter = Int((recordRadius * 2 * scale).rounded(.up))
        guard diameter > 16, diameter != renderedDiameter || artwork !== renderedArtwork else { return }
        renderedDiameter = diameter
        renderedArtwork = artwork
        let image = RecordRenderer.makeImage(diameterPixels: diameter, artwork: artwork)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        recordLayer.contents = image
        recordLayer.contentsScale = scale
        CATransaction.commit()
    }

    // MARK: - Motion

    private func startSpinning() {
        guard window != nil else { return }
        if link == nil {
            let newLink = displayLink(target: self, selector: #selector(frameTick(_:)))
            newLink.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            newLink.add(to: .main, forMode: .common)
            link = newLink
        }
        lastTick = nil
        link?.isPaused = false
    }

    @objc private func frameTick(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick.map { now - $0 } ?? 0
        lastTick = now
        let target = isPlaying ? SpinPhysics.angularVelocity(rpm: style.rpm) : 0
        physics.step(dt: dt, targetVelocity: target)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Records turn clockwise; Core Animation angles are counterclockwise.
        recordLayer.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(physics.angle)))
        CATransaction.commit()

        if !isPlaying, physics.isAtRest {
            link.isPaused = true
            lastTick = nil
        }
    }

    private func setArmTimer(running: Bool) {
        armTimer?.invalidate()
        armTimer = nil
        guard running else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.moveArm(duration: 1, timing: .linear) }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        armTimer = timer
    }

    private func moveArm(duration: CFTimeInterval, timing: CAMediaTimingFunctionName) {
        guard style.showTonearm else { return }
        let angle: Double
        if isPlaying, let nowPlaying {
            angle = geometry.playingAngle(progress: nowPlaying.progress(at: Date()))
        } else {
            angle = geometry.restAngle
        }
        CATransaction.begin()
        if duration > 0 {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: timing))
        } else {
            CATransaction.setDisableActions(true)
        }
        armLayer.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(angle)))
        CATransaction.commit()
    }

    // MARK: - Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownEvent, !didDrag else { return }
        let dx = event.locationInWindow.x - start.locationInWindow.x
        let dy = event.locationInWindow.y - start.locationInWindow.y
        if dx * dx + dy * dy > 9 {
            didDrag = true
            window?.performDrag(with: start)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownEvent = nil }
        if mouseDownEvent != nil, !didDrag { onClick?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?()
    }
}
