import AppKit
import QuartzCore
import SpindleCore

/// The turntable, built from Core Animation layers.
///
/// Every part lives on a `CATransformLayer` "deck" at its real height above
/// the plinth (platter, record, arm, pivot cap). In 3D mode the deck leans
/// back and is viewed in perspective, so those heights turn into parallax, the
/// plinth shows its front edge, and the arm's shadow falls on the record.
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
        var perspective = true
        var rpm: Double = 100.0 / 3.0

        var layout: TurntableLayout {
            TurntableLayout(showTonearm: showTonearm, showPlinth: showPlinth,
                            tilt: perspective ? Settings.tilt : 0)
        }
    }

    var style = Style() {
        didSet {
            guard style != oldValue else { return }
            applyColors()
            renderedPlinthKey = nil
            needsLayout = true
        }
    }

    var onClick: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    /// Heights above the plinth surface, in record radii.
    private enum Height {
        static let platterSide: CGFloat = 0
        static let platter: CGFloat = 0.03
        static let record: CGFloat = 0.04
        static let armShadow: CGFloat = 0.042
        static let pivotBase: CGFloat = 0.03
        static let restPost: CGFloat = 0.05
        static let arm: CGFloat = 0.085
        static let pivotCap: CGFloat = 0.09
    }

    // Containers.
    private let perspectiveLayer = CALayer()
    private let deck = CATransformLayer()

    // Deck layers, back to front.
    private let groundShadowLayer = CALayer()
    private let plinthEdgeLayer = CAGradientLayer()
    private let plinthLayer = CALayer()
    private let ledLayer = CALayer()
    private let knobLayer = CALayer()
    private let platterSideLayer = CALayer()
    private let platterLayer = CALayer()
    private let recordShadowLayer = CALayer()
    private let recordLayer = CALayer()
    private let sheenLayer = CAGradientLayer()
    private let sheenMask = CAShapeLayer()
    private let armShadowLayer = CALayer()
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
    private var renderedPlinthKey: String?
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
            updateLED(animated: true)
        } else if playing {
            moveArm(duration: 1.0, timing: .linear)
        }
    }

    // MARK: - Layer setup

    private func buildLayers() {
        guard let root = layer else { return }
        root.addSublayer(perspectiveLayer)
        perspectiveLayer.addSublayer(deck)

        let parts: [CALayer] = [
            groundShadowLayer, plinthEdgeLayer, plinthLayer, ledLayer, knobLayer,
            platterSideLayer, platterLayer, recordShadowLayer, recordLayer, sheenLayer,
            armShadowLayer, restPostLayer, pivotBaseLayer, armLayer, pivotCapLayer,
        ]
        parts.forEach(deck.addSublayer)
        [tubeLayer, counterweightLayer, headshellLayer].forEach(armLayer.addSublayer)

        recordLayer.contentsGravity = .resize
        recordLayer.minificationFilter = .trilinear
        recordLayer.magnificationFilter = .linear
        plinthLayer.contentsGravity = .resize

        groundShadowLayer.shadowColor = NSColor.black.cgColor
        recordShadowLayer.backgroundColor = NSColor.black.cgColor
        recordShadowLayer.shadowColor = NSColor.black.cgColor
        recordShadowLayer.shadowOpacity = 0.5
        armShadowLayer.shadowColor = NSColor.black.cgColor
        armShadowLayer.shadowOpacity = 0.45

        sheenLayer.type = .conic
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 1)
        sheenLayer.colors = [
            NSColor.clear, NSColor.white.withAlphaComponent(0.10), NSColor.clear, NSColor.clear,
            NSColor.white.withAlphaComponent(0.06), NSColor.clear, NSColor.clear,
        ].map(\.cgColor)
        sheenLayer.locations = [0, 0.07, 0.17, 0.5, 0.57, 0.67, 1]
        sheenMask.fillRule = .evenOdd
        sheenLayer.mask = sheenMask

        ledLayer.shadowColor = NSColor(srgbRed: 1, green: 0.35, blue: 0.2, alpha: 1).cgColor
        ledLayer.shadowOffset = .zero
        tubeLayer.lineWidth = 0.5
        headshellLayer.lineWidth = 0.5
    }

    private func applyColors() {
        let theme = style.theme
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let edge = PlinthRenderer.edgeColors(for: theme)
        plinthEdgeLayer.colors = edge.map(\.cgColor)

        let aluminium = theme != .light
        platterLayer.backgroundColor = (aluminium
            ? NSColor(srgbRed: 0.74, green: 0.75, blue: 0.77, alpha: 1)
            : NSColor(srgbRed: 0.70, green: 0.70, blue: 0.72, alpha: 1)).cgColor
        platterSideLayer.backgroundColor = NSColor(srgbRed: 0.36, green: 0.36, blue: 0.38, alpha: 1).cgColor

        let metal = NSColor(srgbRed: 0.82, green: 0.83, blue: 0.85, alpha: 1).cgColor
        let metalEdge = NSColor(srgbRed: 0.42, green: 0.42, blue: 0.45, alpha: 1).cgColor
        let charcoal = NSColor(srgbRed: 0.15, green: 0.15, blue: 0.16, alpha: 1).cgColor
        pivotBaseLayer.backgroundColor = (theme == .light
            ? NSColor(srgbRed: 0.78, green: 0.78, blue: 0.80, alpha: 1)
            : NSColor(srgbRed: 0.22, green: 0.22, blue: 0.24, alpha: 1)).cgColor
        pivotBaseLayer.borderColor = NSColor.black.withAlphaComponent(0.3).cgColor
        pivotBaseLayer.borderWidth = 1
        pivotCapLayer.backgroundColor = metal
        pivotCapLayer.borderColor = metalEdge
        pivotCapLayer.borderWidth = 0.5
        restPostLayer.backgroundColor = charcoal
        knobLayer.backgroundColor = metal
        knobLayer.borderColor = metalEdge
        knobLayer.borderWidth = 0.5
        tubeLayer.fillColor = metal
        tubeLayer.strokeColor = metalEdge
        counterweightLayer.fillColor = charcoal
        counterweightLayer.strokeColor = metalEdge
        headshellLayer.fillColor = charcoal
        headshellLayer.strokeColor = metalEdge
        CATransaction.commit()
        updateLED(animated: false)
    }

    private func updateLED(animated: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.4 : 0)
        if !animated { CATransaction.setDisableActions(true) }
        ledLayer.backgroundColor = (isPlaying
            ? NSColor(srgbRed: 1, green: 0.42, blue: 0.25, alpha: 1)
            : NSColor(srgbRed: 0.35, green: 0.16, blue: 0.12, alpha: 1)).cgColor
        ledLayer.shadowOpacity = isPlaying ? 0.9 : 0
        CATransaction.commit()
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        let layout = style.layout
        let w = Double(bounds.width), h = Double(bounds.height)
        let r = CGFloat(layout.recordRadius(fittingWidth: w, height: h))
        recordRadius = r
        guard r > 1 else { return }
        let origin = layout.deckOrigin(fittingWidth: w, height: h)
        let deckW = CGFloat(layout.widthUnits) * r, deckH = CGFloat(layout.heightUnits) * r

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Perspective container: its centre is where the deck origin projects to.
        perspectiveLayer.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
        perspectiveLayer.position = CGPoint(x: origin.x, y: origin.y)
        var perspective = CATransform3DIdentity
        if layout.isPerspective {
            perspective.m34 = -1 / (CGFloat(TurntableLayout.eyeDistanceUnits) * r)
        }
        perspectiveLayer.sublayerTransform = perspective

        // Deck: origin at the centre of the plinth box.
        deck.bounds = CGRect(x: -deckW / 2, y: -deckH / 2, width: deckW, height: deckH)
        deck.position = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
        deck.transform = CATransform3DMakeRotation(-CGFloat(layout.tilt), 1, 0, 0)

        let plinthRect = deck.bounds
        let showPlinth = style.showPlinth
        let thickness = CGFloat(TurntableLayout.plinthThicknessUnits) * r
        let c = CGPoint(x: CGFloat(layout.recordOffset.x) * r, y: CGFloat(layout.recordOffset.y) * r)

        // Plinth top, front edge and the shadow it casts on the desk.
        plinthLayer.frame = plinthRect
        plinthLayer.isHidden = !showPlinth
        renderPlinthIfNeeded(size: plinthRect.size, radius: r * 0.09)

        plinthEdgeLayer.isHidden = !(showPlinth && layout.isPerspective)
        plinthEdgeLayer.bounds = CGRect(x: 0, y: 0, width: plinthRect.width - r * 0.02, height: thickness)
        plinthEdgeLayer.anchorPoint = CGPoint(x: 0.5, y: 1)
        plinthEdgeLayer.position = CGPoint(x: 0, y: plinthRect.minY)
        plinthEdgeLayer.cornerRadius = r * 0.03
        // Hinge the face down from the plinth's front edge.
        plinthEdgeLayer.transform = CATransform3DMakeRotation(.pi / 2, 1, 0, 0)

        let shadowRect = showPlinth ? plinthRect.insetBy(dx: r * 0.04, dy: r * 0.04) : square(c, r * 0.98)
        groundShadowLayer.frame = shadowRect
        groundShadowLayer.zPosition = showPlinth ? -thickness : -0.01 * r
        groundShadowLayer.shadowPath = showPlinth
            ? CGPath(roundedRect: CGRect(origin: .zero, size: shadowRect.size), cornerWidth: r * 0.1, cornerHeight: r * 0.1, transform: nil)
            : CGPath(ellipseIn: CGRect(origin: .zero, size: shadowRect.size), transform: nil)
        groundShadowLayer.shadowOpacity = layout.isPerspective ? 0.55 : 0
        groundShadowLayer.shadowRadius = r * 0.08
        groundShadowLayer.shadowOffset = CGSize(width: 0, height: -r * 0.04)

        // Speed knob and strobe light in the front-right corner.
        let ledCentre = CGPoint(x: plinthRect.maxX - r * 0.17, y: plinthRect.minY + r * 0.13)
        ledLayer.frame = square(ledCentre, r * 0.022)
        ledLayer.cornerRadius = r * 0.022
        ledLayer.shadowRadius = r * 0.03
        ledLayer.zPosition = 0.005 * r
        knobLayer.frame = square(CGPoint(x: ledCentre.x - r * 0.17, y: ledCentre.y), r * 0.05)
        knobLayer.cornerRadius = r * 0.05
        knobLayer.zPosition = 0.015 * r
        [ledLayer, knobLayer].forEach { $0.isHidden = !showPlinth || !style.showTonearm }

        // Platter, record and sheen.
        let platterR = r * 1.035
        for (layer, height) in [(platterSideLayer, Height.platterSide), (platterLayer, Height.platter)] {
            layer.frame = square(c, platterR)
            layer.cornerRadius = platterR
            layer.zPosition = height * r
            layer.isHidden = !showPlinth
        }

        recordShadowLayer.frame = square(c, r)
        recordShadowLayer.cornerRadius = r
        recordShadowLayer.zPosition = Height.platter * r + 0.5
        recordShadowLayer.shadowRadius = r * 0.03
        recordShadowLayer.shadowOffset = CGSize(width: 0, height: -r * 0.012)
        recordShadowLayer.shadowPath = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r), transform: nil)

        recordLayer.bounds = CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)
        recordLayer.position = c
        recordLayer.zPosition = Height.record * r

        sheenLayer.frame = square(c, r)
        sheenLayer.zPosition = Height.record * r + 0.5
        let ring = CGMutablePath()
        ring.addEllipse(in: CGRect(x: r * 0.015, y: r * 0.015, width: r * 1.97, height: r * 1.97))
        let label = r * RecordRenderer.labelFraction
        ring.addEllipse(in: CGRect(x: r - label, y: r - label, width: label * 2, height: label * 2))
        sheenMask.frame = sheenLayer.bounds
        sheenMask.path = ring

        layoutTonearm(center: c, radius: r, perspective: layout.isPerspective)
        CATransaction.commit()

        renderRecordIfNeeded()
        moveArm(duration: 0, timing: .linear)
    }

    private func layoutTonearm(center c: CGPoint, radius r: CGFloat, perspective: Bool) {
        let hidden = !style.showTonearm
        [restPostLayer, pivotBaseLayer, armLayer, pivotCapLayer, armShadowLayer].forEach { $0.isHidden = hidden }

        let pivot = CGPoint(x: c.x + CGFloat(geometry.pivotX) * r, y: c.y + CGFloat(geometry.pivotY) * r)
        let length = CGFloat(geometry.armLength) * r

        pivotBaseLayer.frame = square(pivot, r * 0.15)
        pivotBaseLayer.cornerRadius = r * 0.15
        pivotBaseLayer.zPosition = Height.pivotBase * r
        pivotCapLayer.frame = square(pivot, r * 0.065)
        pivotCapLayer.cornerRadius = r * 0.065
        pivotCapLayer.zPosition = Height.pivotCap * r

        let rest = geometry.restAngle
        let along = 0.7 * length
        let post = CGPoint(x: pivot.x + along * CGFloat(sin(rest)), y: pivot.y - along * CGFloat(cos(rest)))
        restPostLayer.frame = square(post, r * 0.038)
        restPostLayer.cornerRadius = r * 0.038
        restPostLayer.zPosition = Height.restPost * r

        // Arm coordinates: pivot at the origin, the arm hanging down -y.
        let armBounds = CGRect(x: -0.2 * r, y: -(length + 0.15 * r), width: 0.4 * r, height: length + 0.5 * r)
        let anchor = CGPoint(x: -armBounds.minX / armBounds.width, y: -armBounds.minY / armBounds.height)
        for container in [armLayer, armShadowLayer] {
            container.setAffineTransform(.identity)
            container.bounds = armBounds
            container.anchorPoint = anchor
        }
        armLayer.position = pivot
        armLayer.zPosition = Height.arm * r
        // The arm floats above the record, so its shadow lands offset from it.
        armShadowLayer.position = CGPoint(x: pivot.x + r * 0.03, y: pivot.y - r * 0.045)
        armShadowLayer.zPosition = Height.armShadow * r
        armShadowLayer.shadowRadius = r * 0.014
        armShadowLayer.shadowOffset = .zero
        armShadowLayer.shadowOpacity = perspective ? 0.5 : 0.35

        for shape in [tubeLayer, counterweightLayer, headshellLayer] {
            shape.bounds = armBounds
            shape.position = CGPoint(x: armBounds.midX, y: armBounds.midY)
        }

        let tubeWidth = max(2, r * 0.034)
        let tube = CGPath(
            roundedRect: CGRect(x: -tubeWidth / 2, y: -length + 0.08 * r, width: tubeWidth, height: length + 0.14 * r),
            cornerWidth: tubeWidth / 2, cornerHeight: tubeWidth / 2, transform: nil)
        let weight = CGPath(
            roundedRect: CGRect(x: -0.06 * r, y: 0.12 * r, width: 0.12 * r, height: 0.17 * r),
            cornerWidth: 0.025 * r, cornerHeight: 0.025 * r, transform: nil)
        let head = CGMutablePath()
        head.move(to: CGPoint(x: -0.035 * r, y: -length + 0.13 * r))
        head.addLine(to: CGPoint(x: 0.04 * r, y: -length + 0.11 * r))
        head.addLine(to: CGPoint(x: 0.05 * r, y: -length - 0.04 * r))
        head.addLine(to: CGPoint(x: -0.028 * r, y: -length - 0.02 * r))
        head.closeSubpath()
        tubeLayer.path = tube
        counterweightLayer.path = weight
        headshellLayer.path = head

        // Shadow paths use the layer's bounds coordinates, the same pivot-centred
        // space as the shape layers.
        let silhouette = CGMutablePath()
        silhouette.addPath(tube)
        silhouette.addPath(weight)
        silhouette.addPath(head)
        armShadowLayer.shadowPath = silhouette
    }

    private func square(_ centre: CGPoint, _ radius: CGFloat) -> CGRect {
        CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        renderedDiameter = 0
        renderedPlinthKey = nil
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link = nil
        if window != nil, isPlaying || !physics.isAtRest { startSpinning() }
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func renderRecordIfNeeded() {
        let scale = backingScale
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

    private func renderPlinthIfNeeded(size: CGSize, radius: CGFloat) {
        let scale = backingScale
        let key = "\(style.theme.rawValue)-\(Int(size.width * scale))x\(Int(size.height * scale))"
        guard size.width > 1, key != renderedPlinthKey else { return }
        renderedPlinthKey = key
        plinthLayer.contents = PlinthRenderer.makeImage(
            width: Int(size.width * scale), height: Int(size.height * scale),
            cornerRadius: radius * scale, theme: style.theme)
        plinthLayer.contentsScale = scale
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
        let rotation = CGAffineTransform(rotationAngle: CGFloat(angle))
        armLayer.setAffineTransform(rotation)
        armShadowLayer.setAffineTransform(rotation)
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
