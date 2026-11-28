import AppKit
import CoreImage
import os
import SceneKit
import SpindleCore

/// One album sleeve lying on the desk next to the turntable.
struct DeskSleeve: Equatable {
    var id: String
    var image: NSImage?
    var track: PlayedTrack

    static func == (a: DeskSleeve, b: DeskSleeve) -> Bool { a.id == b.id && a.image === b.image }
}

/// The 3D turntable: a SceneKit scene of a real deck lying flat on the desk,
/// seen from above and to the side, lit by a key light that casts soft
/// shadows onto an invisible floor (so they land on your wallpaper).
///
/// Units are record radii, y is up, and the deck's 2D layout (x right, y away
/// from you) maps to scene (x, -z). The record spins under `SpinPhysics`,
/// stepped on SceneKit's render thread; the scene only renders continuously
/// while the platter is moving.
@MainActor
final class SceneTurntableView: SCNView {
    struct Style: Equatable {
        var theme: Settings.Theme = .walnut
        var showTonearm = true
        var rpm: Double = 100.0 / 3.0
    }

    var onToggle: (() -> Void)?
    var onPlaySleeve: ((PlayedTrack) -> Void)?
    var menuProvider: (() -> NSMenu?)?

    private(set) var style = Style()
    private let layout = TurntableLayout(showTonearm: true, showPlinth: true)
    private let geometry = TonearmGeometry()
    private let driver = SpinDriver()

    private let root = SCNNode()
    private let deckNode = SCNNode()
    private let plinthNode = SCNNode()
    private let recordNode = SCNNode()
    private let armNode = SCNNode()
    private let armParts = SCNNode()
    private let ledNode = SCNNode()
    private let sleevesNode = SCNNode()
    private let cameraNode = SCNNode()

    private var nowPlaying: NowPlaying?
    private var artwork: NSImage?
    private var renderedArtwork: NSImage?
    private var sleeves: [DeskSleeve] = []
    private var isPlayingTrack = false
    private var armTimer: Timer?
    private var spinDownTask: Task<Void, Never>?

    private var mouseDownEvent: NSEvent?
    private var didDrag = false

    static let plinthHeight: CGFloat = 0.26

    init() {
        super.init(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        preferredFramesPerSecond = 30
        rendersContinuously = false
        delegate = driver

        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = Self.environmentImage()
        scene.lightingEnvironment.intensity = 0.55
        scene.rootNode.addChildNode(root)
        self.scene = scene

        buildLights()
        buildFloor()
        root.addChildNode(deckNode)
        root.addChildNode(sleevesNode)
        buildDeck()
        driver.recordNode = recordNode
        applyStyle()
        frameCamera(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Public

    func update(style newStyle: Style, nowPlaying: NowPlaying?, artwork: NSImage?, sleeves newSleeves: [DeskSleeve]) {
        if newStyle != style {
            style = newStyle
            applyStyle()
        }
        driver.setRPM(style.rpm)

        self.nowPlaying = nowPlaying
        if artwork !== renderedArtwork {
            self.artwork = artwork
            renderedArtwork = artwork
            applyRecordTexture()
        }

        if newSleeves != sleeves {
            sleeves = newSleeves
            layoutSleeves()
            frameCamera(animated: true)
        }

        let playing = nowPlaying?.isPlaying ?? false
        if playing != isPlayingTrack {
            isPlayingTrack = playing
            driver.setPlaying(playing)
            setContinuousRendering(playing)
            setArmTimer(running: playing)
            moveArm(duration: 0.9)
            updateLED()
        } else if playing {
            moveArm(duration: 1)
        }
    }

    // MARK: - Scene construction

    private func buildLights() {
        let key = SCNLight()
        key.type = .directional
        key.intensity = 850
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.position = SCNVector3(-4, 9, -3)
        keyNode.look(at: SCNVector3(0.8, 0, 0.4))
        root.addChildNode(keyNode)

        let fill = SCNLight()
        fill.type = .ambient
        fill.intensity = 220
        let fillNode = SCNNode()
        fillNode.light = fill
        root.addChildNode(fillNode)
    }

    /// Soft contact shadows. SceneKit's shadow maps cannot draw onto a
    /// transparent window, so each object gets a blurred shadow card instead,
    /// offset away from the key light (back left).
    static func shadowNode(width: CGFloat, length: CGFloat, corner: CGFloat, opacity: CGFloat) -> SCNNode {
        let plane = SCNPlane(width: width * 1.22, height: length * 1.22)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = ShadowImage.make(aspect: width / length, corner: corner)
        m.writesToDepthBuffer = false
        m.blendMode = .alpha
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.opacity = opacity
        node.castsShadow = false
        return node
    }

    private func buildFloor() {
        let shadow = Self.shadowNode(width: CGFloat(layout.widthUnits), length: CGFloat(layout.heightUnits),
                                     corner: 0.06, opacity: 0.7)
        shadow.position = SCNVector3(0.16, -Self.plinthHeight - 0.03, 0.22)
        root.addChildNode(shadow)
    }

    private func buildDeck() {
        let w = CGFloat(layout.widthUnits), d = CGFloat(layout.heightUnits), h = Self.plinthHeight
        let plinth = SCNBox(width: w, height: h, length: d, chamferRadius: 0.05)
        plinthNode.geometry = plinth
        plinthNode.position = SCNVector3(0, -h / 2, 0)
        deckNode.addChildNode(plinthNode)

        // Feet lift the base off the desk a hair so it reads as an object.
        for (fx, fz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] {
            let foot = SCNNode(geometry: SCNCylinder(radius: 0.11, height: 0.04))
            foot.geometry?.firstMaterial = Self.material(color: NSColor(white: 0.08, alpha: 1), roughness: 0.6)
            foot.position = SCNVector3(CGFloat(fx) * (w / 2 - 0.25), -h - 0.0, CGFloat(fz) * (d / 2 - 0.25))
            deckNode.addChildNode(foot)
        }

        let c = recordCenter
        // Platter: brushed aluminium.
        let platter = SCNNode(geometry: SCNCylinder(radius: 1.035, height: 0.05))
        platter.geometry?.firstMaterial = Self.material(color: NSColor(white: 0.45, alpha: 1), roughness: 0.45, metalness: 1)
        platter.position = SCNVector3(c.x, 0.025, c.z)
        platter.name = "record"
        deckNode.addChildNode(platter)

        // Record: textured top, black edge. It turns about its own y axis.
        let record = SCNCylinder(radius: 1, height: 0.014)
        record.radialSegmentCount = 128
        let edge = Self.material(color: NSColor(white: 0.03, alpha: 1), roughness: 0.3)
        // Blinn rather than PBR: the studio environment would grey out the vinyl.
        let top = SCNMaterial()
        top.lightingModel = .blinn
        top.specular.contents = NSColor(white: 0.35, alpha: 1)
        top.shininess = 0.5
        record.materials = [edge, top, edge]
        recordNode.geometry = record
        recordNode.position = SCNVector3(c.x, 0.05 + 0.007, c.z)
        recordNode.name = "record"
        deckNode.addChildNode(recordNode)

        // Spindle.
        let spindle = SCNNode(geometry: SCNCylinder(radius: 0.022, height: 0.05))
        spindle.geometry?.firstMaterial = Self.material(color: NSColor(white: 0.85, alpha: 1), roughness: 0.2, metalness: 1)
        spindle.position = SCNVector3(c.x, 0.075, c.z)
        deckNode.addChildNode(spindle)

        buildTonearm()

        // Speed knob and strobe light, front right.
        let knob = SCNNode(geometry: SCNCylinder(radius: 0.06, height: 0.04))
        knob.geometry?.firstMaterial = Self.material(color: NSColor(white: 0.82, alpha: 1), roughness: 0.25, metalness: 1)
        knob.position = SCNVector3(w / 2 - 0.36, 0.02, d / 2 - 0.15)
        deckNode.addChildNode(knob)
        ledNode.geometry = SCNCylinder(radius: 0.022, height: 0.012)
        ledNode.position = SCNVector3(w / 2 - 0.18, 0.006, d / 2 - 0.15)
        deckNode.addChildNode(ledNode)
        updateLED()
    }

    private var recordCenter: SCNVector3 {
        SCNVector3(CGFloat(layout.recordOffset.x), 0, -CGFloat(layout.recordOffset.y))
    }

    private var pivotPosition: SCNVector3 {
        let c = recordCenter
        return SCNVector3(c.x + CGFloat(geometry.pivotX), 0, c.z - CGFloat(geometry.pivotY))
    }

    private func buildTonearm() {
        let chrome = Self.material(color: NSColor(white: 0.86, alpha: 1), roughness: 0.18, metalness: 1)
        let black = Self.material(color: NSColor(white: 0.07, alpha: 1), roughness: 0.4)
        let p = pivotPosition
        let armHeight: CGFloat = 0.17

        let base = SCNNode(geometry: SCNCylinder(radius: 0.15, height: 0.05))
        base.geometry?.firstMaterial = Self.material(color: NSColor(white: 0.16, alpha: 1), roughness: 0.35, metalness: 0.6)
        base.position = SCNVector3(p.x, 0.025, p.z)
        let pillar = SCNNode(geometry: SCNCylinder(radius: 0.045, height: armHeight - 0.05))
        pillar.geometry?.firstMaterial = chrome
        pillar.position = SCNVector3(p.x, 0.05 + (armHeight - 0.05) / 2, p.z)

        // Rest post, where the arm parks.
        let length = CGFloat(geometry.armLength)
        let rest = geometry.restAngle
        let along = 0.7 * length
        let post = SCNNode(geometry: SCNCylinder(radius: 0.035, height: armHeight - 0.02))
        post.geometry?.firstMaterial = black
        post.position = SCNVector3(p.x + along * CGFloat(sin(rest)), (armHeight - 0.02) / 2, p.z + along * CGFloat(cos(rest)))

        // The arm hangs toward +z (towards you) at angle 0, tilting down to the record.
        armNode.position = SCNVector3(p.x, armHeight, p.z)
        armParts.eulerAngles.x = 0.055

        let tube = SCNNode(geometry: SCNCylinder(radius: 0.018, height: length + 0.1))
        tube.geometry?.firstMaterial = chrome
        tube.eulerAngles.x = .pi / 2
        tube.position = SCNVector3(0, 0, (length - 0.1) / 2)

        let weight = SCNNode(geometry: SCNCylinder(radius: 0.07, height: 0.17))
        weight.geometry?.firstMaterial = black
        weight.eulerAngles.x = .pi / 2
        weight.position = SCNVector3(0, 0, -0.2)

        let head = SCNNode(geometry: SCNBox(width: 0.085, height: 0.03, length: 0.17, chamferRadius: 0.008))
        head.geometry?.firstMaterial = black
        head.position = SCNVector3(0.01, -0.02, length - 0.02)
        head.eulerAngles.y = -0.3

        let lift = SCNNode(geometry: SCNBox(width: 0.07, height: 0.008, length: 0.012, chamferRadius: 0.003))
        lift.geometry?.firstMaterial = chrome
        lift.position = SCNVector3(0.07, -0.01, length - 0.04)

        let hub = SCNNode(geometry: SCNSphere(radius: 0.055))
        hub.geometry?.firstMaterial = chrome

        [tube, weight, head, lift, hub].forEach(armParts.addChildNode)
        armNode.addChildNode(armParts)
        let tonearm = SCNNode()
        tonearm.name = "tonearm"
        [base, pillar, post, armNode].forEach(tonearm.addChildNode)
        deckNode.addChildNode(tonearm)
        moveArm(duration: 0)
    }

    // MARK: - Materials

    private func applyStyle() {
        let box = plinthNode.geometry as? SCNBox
        let top = Self.material(color: .white, roughness: style.theme == .dark ? 0.22 : 0.45)
        top.diffuse.contents = PlinthRenderer.makeImage(width: 1160, height: 960, cornerRadius: 0, theme: style.theme)
        let sideColor = PlinthRenderer.edgeColors(for: style.theme)[0]
        let side = Self.material(color: sideColor, roughness: style.theme == .dark ? 0.25 : 0.5)
        if style.theme == .walnut {
            side.diffuse.contents = PlinthRenderer.makeImage(width: 1160, height: 120, cornerRadius: 0, theme: .walnut)
            side.multiply.contents = NSColor(white: 0.7, alpha: 1)
        }
        // SCNBox materials: front, right, back, left, top, bottom.
        box?.materials = [side, side, side, side, top, side]
        deckNode.childNode(withName: "tonearm", recursively: false)?.isHidden = !style.showTonearm
    }

    private func applyRecordTexture() {
        guard let record = recordNode.geometry as? SCNCylinder else { return }
        let image = RecordRenderer.makeImage(diameterPixels: 1024, artwork: artwork)
        let top = record.materials[1]
        top.diffuse.contents = image
        top.diffuse.mipFilter = .linear
    }

    private func updateLED() {
        let on = isPlayingTrack
        let m = Self.material(color: on ? NSColor(srgbRed: 1, green: 0.38, blue: 0.2, alpha: 1)
                                        : NSColor(srgbRed: 0.3, green: 0.12, blue: 0.08, alpha: 1), roughness: 0.4)
        m.emission.contents = on ? NSColor(srgbRed: 1, green: 0.35, blue: 0.15, alpha: 1) : NSColor.black
        ledNode.geometry?.firstMaterial = m
    }

    static func material(color: NSColor, roughness: CGFloat, metalness: CGFloat = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.roughness.contents = roughness
        m.metalness.contents = metalness
        return m
    }

    /// A soft studio backdrop for reflections: bright overhead, dim below.
    private static func environmentImage() -> NSImage {
        NSImage(size: NSSize(width: 512, height: 256), flipped: false) { rect in
            NSGradient(colors: [NSColor(white: 0.08, alpha: 1), NSColor(white: 0.35, alpha: 1),
                                NSColor(white: 0.95, alpha: 1)],
                       atLocations: [0, 0.55, 1], colorSpace: .sRGB)?.draw(in: rect, angle: 90)
            NSColor(white: 1, alpha: 0.9).setFill()
            NSBezierPath(roundedRect: NSRect(x: 150, y: 200, width: 120, height: 34), xRadius: 8, yRadius: 8).fill()
            return true
        }
    }

    // MARK: - Sleeves

    private func layoutSleeves() {
        sleevesNode.childNodes.forEach { $0.removeFromParentNode() }
        let size: CGFloat = 1.9
        let floorY = -Self.plinthHeight
        let startX = CGFloat(layout.widthUnits) / 2 + 0.35 + size / 2
        for (index, sleeve) in sleeves.enumerated() {
            let box = SCNBox(width: size, height: 0.022, length: size, chamferRadius: 0.006)
            let cover = Self.material(color: NSColor(white: 0.25, alpha: 1), roughness: 0.55)
            cover.diffuse.contents = sleeve.image ?? NSColor(white: 0.25, alpha: 1)
            let card = Self.material(color: NSColor(white: 0.85, alpha: 1), roughness: 0.8)
            box.materials = [card, card, card, card, cover, card]
            let node = SCNNode(geometry: box)
            node.name = "sleeve:\(index)"

            // A loose fan: each sleeve slides right and forward, turned a little,
            // newest on top. The jitter is seeded by the album so it is stable.
            var random = SplitMix64(seed: UInt64(truncatingIfNeeded: sleeve.id.hashValueStable))
            let jitter = (random.nextUnit() - 0.5)
            let x = startX + CGFloat(index) * 0.62
            let z = -0.35 + CGFloat(index) * 0.26 + jitter * 0.15
            node.position = SCNVector3(x, floorY + 0.011 + CGFloat(index) * 0.023, z)
            node.eulerAngles.y = -0.18 + jitter * 0.3 - CGFloat(index) * 0.05
            let shadow = Self.shadowNode(width: size, length: size, corner: 0.01, opacity: index == 0 ? 0.6 : 0.5)
            shadow.position = SCNVector3(0.08, -0.012, 0.11)
            node.addChildNode(shadow)
            sleevesNode.addChildNode(node)
        }
        // The newest album has its record half out of the sleeve.
        if let last = sleeves.last, let lastNode = sleevesNode.childNodes.last,
           let image = RecordRenderer.makeImage(diameterPixels: 700, artwork: last.image) {
            let disc = SCNCylinder(radius: 0.9, height: 0.012)
            let edge = Self.material(color: NSColor(white: 0.03, alpha: 1), roughness: 0.3)
            let top = Self.material(color: .black, roughness: 0.32)
            top.diffuse.contents = image
            disc.materials = [edge, top, edge]
            let node = SCNNode(geometry: disc)
            node.name = lastNode.name
            node.position = SCNVector3(0, -0.004, -0.95)
            lastNode.addChildNode(node)
            lastNode.position.y += 0.012
        }
    }

    // MARK: - Camera

    /// Frames the deck (and sleeves) from above and to the front right.
    private func frameCamera(animated: Bool) {
        if cameraNode.camera == nil {
            let camera = SCNCamera()
            camera.fieldOfView = 26
            camera.projectionDirection = .horizontal
            camera.zNear = 0.5
            camera.zFar = 60
            camera.wantsHDR = false
            cameraNode.camera = camera
            root.addChildNode(cameraNode)
            pointOfView = cameraNode
        }
        let halfW = CGFloat(layout.widthUnits) / 2
        var maxX = halfW
        if !sleeves.isEmpty {
            maxX = halfW + 0.35 + 1.9 + CGFloat(sleeves.count - 1) * 0.62
        }
        let target = SCNVector3((-halfW + maxX) / 2 - 0.05, -0.2, 0.05)
        let span = maxX + halfW
        let distance = max(9.4, span * 2.5)
        let elevation: CGFloat = 54 * .pi / 180
        let azimuth: CGFloat = 16 * .pi / 180
        let position = SCNVector3(target.x + distance * cos(elevation) * sin(azimuth),
                                  target.y + distance * sin(elevation),
                                  target.z + distance * cos(elevation) * cos(azimuth))
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.8 : 0
        cameraNode.position = position
        cameraNode.look(at: target)
        SCNTransaction.commit()
    }

    // MARK: - Motion

    private func setContinuousRendering(_ playing: Bool) {
        spinDownTask?.cancel()
        if playing {
            rendersContinuously = true
        } else {
            // Keep drawing while the platter coasts to a stop, then go idle.
            spinDownTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(4.5))
                guard let self, !Task.isCancelled, !self.isPlayingTrack else { return }
                self.rendersContinuously = false
            }
        }
    }

    private func setArmTimer(running: Bool) {
        armTimer?.invalidate()
        armTimer = nil
        guard running else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.moveArm(duration: 1) }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        armTimer = timer
    }

    private func moveArm(duration: CFTimeInterval) {
        let angle: Double
        if isPlayingTrack, let nowPlaying {
            angle = geometry.playingAngle(progress: nowPlaying.progress(at: Date()))
        } else {
            angle = geometry.restAngle
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: duration > 0.95 ? .linear : .easeInEaseOut)
        armNode.eulerAngles.y = CGFloat(angle)
        // Lift the arm while it travels to or from the rest.
        armParts.eulerAngles.x = isPlayingTrack ? 0.055 : 0.0
        SCNTransaction.commit()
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
        guard mouseDownEvent != nil, !didDrag else { return }
        let point = convert(event.locationInWindow, from: nil)
        let hits = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
        guard let name = hits.first.flatMap({ hit in
            sequence(first: hit.node, next: { $0.parent }).compactMap(\.name).first
        }) else { return }
        if name == "record" || name == "tonearm" {
            onToggle?()
        } else if name.hasPrefix("sleeve:"), let index = Int(name.dropFirst(7)), sleeves.indices.contains(index) {
            onPlaySleeve?(sleeves[index].track)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
}

/// Steps the platter on SceneKit's render thread.
private final class SpinDriver: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    private struct State {
        var physics = SpinPhysics()
        var playing = false
        var rpm = 100.0 / 3.0
        var lastTime: TimeInterval?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    nonisolated(unsafe) weak var recordNode: SCNNode?

    func setPlaying(_ playing: Bool) { state.withLock { $0.playing = playing } }
    func setRPM(_ rpm: Double) { state.withLock { $0.rpm = rpm } }

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let angle: Double = state.withLock { s in
            let dt = s.lastTime.map { time - $0 } ?? 0
            s.lastTime = time
            let target = s.playing ? SpinPhysics.angularVelocity(rpm: s.rpm) : 0
            s.physics.step(dt: dt, targetVelocity: target)
            return s.physics.angle
        }
        // Clockwise seen from above is a negative turn about +y.
        recordNode?.eulerAngles.y = -CGFloat(angle)
    }
}

private extension String {
    /// FNV-1a, so sleeve jitter is the same on every launch (hashValue is seeded per process).
    var hashValueStable: UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return hash
    }
}

/// A blurred rounded rectangle, black with soft alpha edges.
enum ShadowImage {
    nonisolated(unsafe) private static var cache: [String: CGImage] = [:]

    @MainActor
    static func make(aspect: CGFloat, corner: CGFloat) -> CGImage? {
        let key = String(format: "%.3f-%.3f", aspect, corner)
        if let hit = cache[key] { return hit }
        let height = 256, width = max(32, Int(256 * aspect))
        let pad = CGFloat(min(width, height)) * 0.09
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: pad, dy: pad)
        let radius = corner * CGFloat(min(width, height))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        guard let sharp = ctx.makeImage() else { return nil }
        let input = CIImage(cgImage: sharp)
        let blurred = input.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(pad) * 0.45)
            .cropped(to: input.extent)
        let image = CIContext().createCGImage(blurred, from: input.extent)
        cache[key] = image
        return image
    }
}
