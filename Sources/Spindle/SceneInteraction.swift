import AppKit
import CoreImage
import SceneKit
import SpindleCore

/// What the pointer is over in the 3D scene.
enum SceneTarget: Equatable {
    case record, tonearm, knob, sleeve(Int), none
}

struct Interaction {
    var isHovering = false
    var hovered: SceneTarget = .none
    var pressed: SceneTarget = .none
    var mouseDownEvent: NSEvent?
    var didDrag = false
    /// Tonearm being dragged by hand, and where it is.
    var armDragAngle: Double?
    /// Record held by hand: its angle, the cursor's last angle around the
    /// spindle, and how far it has been turned in total (forward positive).
    var scratchAngle: Double?
    var scratchCursor: Double = 0
    var scratchTotal: Double = 0
    var flyingSleeve: String?
    var sleeveRest: [String: (SCNVector3, SCNVector3)] = [:]
    var burstUntil = Date.distantPast
}

/// Hands-on 3D: hover cards, cursors, a camera that leans with the mouse,
/// dragging the tonearm to seek, scratching the record, sleeves that fly onto
/// the platter, a top-down view and the speed knob. Everything is driven by
/// input events, so none of it costs anything while you are not touching it.
extension SceneTurntableView {
    // MARK: - Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        interaction.isHovering = true
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        interaction.isHovering = true
        setHovered(target(at: point), at: point)
        leanCamera(toward: point)
    }

    override func mouseExited(with event: NSEvent) {
        interaction.isHovering = false
        setHovered(.none, at: .zero)
        if cameraYawOffset != 0 || cameraPitchOffset != 0 {
            cameraYawOffset = 0
            cameraPitchOffset = 0
            frameCamera(animated: true)
            renderBurst(1)
        }
        NSCursor.arrow.set()
    }

    // MARK: - Hit testing

    func target(at point: NSPoint) -> SceneTarget {
        let hits = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue,
                                            .ignoreHiddenNodes: true])
        guard let node = hits.first?.node,
              let name = sequence(first: node, next: { $0.parent }).compactMap(\.name).first else { return .none }
        switch name {
        case "record": return .record
        case "tonearm": return .tonearm
        case "knob": return .knob
        default:
            if name.hasPrefix("sleeve:"), let index = Int(name.dropFirst(7)), sleeves.indices.contains(index) {
                return .sleeve(index)
            }
            return .none
        }
    }

    /// Where the pointer ray meets the horizontal plane at `height`, in the
    /// deck's record-centred 2D units (x right, y away from you).
    func deckPoint(_ point: NSPoint, height: CGFloat) -> (x: Double, y: Double)? {
        let near = unprojectPoint(SCNVector3(point.x, point.y, 0))
        let far = unprojectPoint(SCNVector3(point.x, point.y, 1))
        let dy = far.y - near.y
        guard abs(dy) > 1e-6 else { return nil }
        let t = (height - near.y) / dy
        let x = near.x + (far.x - near.x) * t
        let z = near.z + (far.z - near.z) * t
        let c = recordCenter
        return (Double(x - c.x), Double(-(z - c.z)))
    }

    // MARK: - Hover

    private func setHovered(_ target: SceneTarget, at point: NSPoint) {
        if target != interaction.hovered {
            if case let .sleeve(old) = interaction.hovered { liftSleeve(old, up: false) }
            if case let .sleeve(new) = target { liftSleeve(new, up: true) }
            interaction.hovered = target
        }
        switch target {
        case .record, .tonearm: NSCursor.openHand.set()
        case .knob, .sleeve: NSCursor.pointingHand.set()
        case .none: NSCursor.arrow.set()
        }
        showCard(for: target, at: point)
    }

    private func showCard(for target: SceneTarget, at point: NSPoint) {
        let lines: [String]
        switch target {
        case .record:
            if let np = nowPlaying {
                let time = np.position(at: Date()).map(Self.clock) ?? "–"
                let length = np.duration.map(Self.clock) ?? "–"
                lines = [np.title, "\(np.artist) · \(time) / \(length)",
                         np.isPlaying ? "Click to pause · drag to scratch" : "Click to play · drag to scratch"]
            } else {
                lines = ["Nothing on the platter", "Play something in Spotify or Music"]
            }
        case .tonearm:
            lines = ["Tonearm", "Drag it onto the record to jump to that part of the song", "Drag it to the rest to pause"]
        case .knob:
            let label = style.rpm > 40 ? "45 RPM" : (style.rpm < 20 ? "Slow" : "33⅓ RPM")
            lines = [label, "Click to change speed"]
        case let .sleeve(index):
            let sleeve = sleeves[index]
            let tracks = sleeve.tracks.prefix(5).map { "• \($0)" }
            lines = [sleeve.track.album.isEmpty ? sleeve.track.title : sleeve.track.album, sleeve.track.artist]
                + tracks + (sleeve.tracks.count > 5 ? ["  +\(sleeve.tracks.count - 5) more"] : [])
                + ["Click to put it on"]
        case .none:
            hoverCard.isHidden = true
            return
        }
        hoverCard.show(lines: lines, near: point, in: bounds)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    private func liftSleeve(_ index: Int, up: Bool) {
        guard sleevesNode.childNodes.indices.contains(index) else { return }
        let node = sleevesNode.childNodes[index]
        let key = node.name ?? "\(index)"
        if interaction.sleeveRest[key] == nil {
            interaction.sleeveRest[key] = (node.position, node.eulerAngles)
        }
        guard let rest = interaction.sleeveRest[key] else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.22
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        if up {
            node.position = SCNVector3(rest.0.x, rest.0.y + 0.28, rest.0.z + 0.08)
            node.eulerAngles = SCNVector3(-0.16, rest.1.y, 0.04)
        } else {
            node.position = rest.0
            node.eulerAngles = rest.1
        }
        SCNTransaction.commit()
        renderBurst(0.5)
    }

    /// The camera leans a few degrees toward the pointer, for parallax.
    private func leanCamera(toward point: NSPoint) {
        guard !topDown, bounds.width > 0, interaction.armDragAngle == nil, interaction.scratchAngle == nil else { return }
        let nx = (point.x / bounds.width) * 2 - 1
        let ny = (point.y / bounds.height) * 2 - 1
        let yaw = -nx * 6 * .pi / 180
        let pitch = ny * 4 * .pi / 180
        guard abs(yaw - cameraYawOffset) > 0.006 || abs(pitch - cameraPitchOffset) > 0.006 else { return }
        cameraYawOffset = yaw
        cameraPitchOffset = pitch
        frameCamera(animated: true)
        renderBurst(0.5)
    }

    // MARK: - Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        interaction.mouseDownEvent = event
        interaction.didDrag = false
        let point = convert(event.locationInWindow, from: nil)
        interaction.pressed = target(at: point)
        switch interaction.pressed {
        case .record:
            NSCursor.closedHand.set()
            if let p = deckPoint(point, height: 0.064) {
                interaction.scratchCursor = atan2(p.y, p.x)
            }
        case .tonearm:
            NSCursor.closedHand.set()
        default:
            break
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = interaction.mouseDownEvent else { return }
        let dx = event.locationInWindow.x - start.locationInWindow.x
        let dy = event.locationInWindow.y - start.locationInWindow.y
        let moved = dx * dx + dy * dy > 9
        let point = convert(event.locationInWindow, from: nil)

        // A real click jiggles by a pixel or two. Until the pointer has really
        // moved, it is still a click: grabbing the arm or the record on that
        // jiggle used to leave them held after the click ended.
        let wasDragging = interaction.didDrag
        interaction.didDrag = wasDragging || moved
        switch interaction.pressed {
        case .tonearm:
            guard interaction.didDrag else { return }
            dragArm(to: point)
        case .record:
            guard interaction.didDrag else { return }
            scratch(to: point)
        default:
            if moved, !wasDragging {
                hoverCard.isHidden = true
                window?.performDrag(with: start)
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            interaction.mouseDownEvent = nil
            interaction.pressed = .none
            // Whatever happened, nothing stays in the hand once the button is up.
            if interaction.scratchAngle != nil {
                interaction.scratchAngle = nil
                interaction.scratchTotal = 0
                driver.hold(at: nil)
                renderBurst(isPlayingTrack ? 0 : 4.5)
            }
            if interaction.armDragAngle != nil {
                interaction.armDragAngle = nil
                moveArm(duration: 0.35)
                renderBurst(0.6)
            }
        }
        guard interaction.mouseDownEvent != nil else { return }
        let point = convert(event.locationInWindow, from: nil)

        switch interaction.pressed {
        case .tonearm where interaction.didDrag:
            dropArm()
        case .record where interaction.didDrag:
            releaseRecord()
        case .record, .tonearm:
            onToggle?()
        case .knob:
            turnKnob()
            onSpeedToggle?()
            // The new speed arrives on the next SwiftUI update; refresh the card after it.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard let self, self.interaction.hovered == .knob else { return }
                self.setHovered(.knob, at: point)
            }
        case let .sleeve(index) where !interaction.didDrag:
            putOnSleeve(index)
        case .none where !interaction.didDrag && event.clickCount == 2:
            topDown.toggle()
            interaction.isHovering = false
            frameCamera(animated: true)
            interaction.isHovering = true
            renderBurst(1.2)
        default:
            break
        }
        setHovered(target(at: point), at: point)
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }

    // MARK: - Tonearm by hand

    private func dragArm(to point: NSPoint) {
        guard let p = deckPoint(point, height: 0.17) else { return }
        // Keep the arm between its rest and the run-out groove.
        let inner = geometry.angle(forRadius: geometry.innerGroove - 0.03) ?? -0.6
        let angle = min(max(geometry.angle(towardX: p.x, y: p.y), inner), geometry.restAngle + 0.04)
        interaction.armDragAngle = angle
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        armNode.eulerAngles.y = CGFloat(angle)
        armParts.eulerAngles.x = 0 // lifted while carried
        SCNTransaction.commit()
        renderBurst(0.3)

        var lines = ["Tonearm"]
        if let progress = geometry.progress(atAngle: angle), let duration = nowPlaying?.duration {
            lines.append("Drop to play from \(Self.clock(progress * duration))")
        } else if abs(angle - geometry.restAngle) < 0.05 {
            lines.append("Drop on the rest to pause")
        } else {
            lines.append("Move it over the record")
        }
        hoverCard.show(lines: lines, near: point, in: bounds)
    }

    private func dropArm() {
        let angle = interaction.armDragAngle ?? geometry.restAngle
        interaction.armDragAngle = nil
        if let progress = geometry.progress(atAngle: angle), let np = nowPlaying {
            if let duration = np.duration { onSeek?(progress * duration) }
            if !np.isPlaying { onToggle?() }
        } else if nowPlaying?.isPlaying == true {
            onToggle?()
        }
        // Lower it into the groove (or settle it on the rest) once the state catches up.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.moveArm(duration: 0.35)
            self?.renderBurst(0.6)
        }
    }

    // MARK: - Scratching

    private func scratch(to point: NSPoint) {
        guard let p = deckPoint(point, height: 0.064) else { return }
        let cursor = atan2(p.y, p.x)
        var delta = cursor - interaction.scratchCursor
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        interaction.scratchCursor = cursor
        // Turning clockwise (cursor angle falling) plays forward.
        let start = interaction.scratchAngle ?? driver.currentAngle
        interaction.scratchAngle = start - delta
        interaction.scratchTotal -= delta
        driver.hold(at: interaction.scratchAngle)
        rendersContinuously = true

        let seconds = SpinPhysics.seconds(forRotation: interaction.scratchTotal, rpm: style.rpm)
        let sign = seconds >= 0 ? "+" : "−"
        hoverCard.show(lines: ["Scratching", "\(sign)\(String(format: "%.1f", abs(seconds))) s"], near: point, in: bounds)
    }

    private func releaseRecord() {
        let total = interaction.scratchTotal
        interaction.scratchAngle = nil
        interaction.scratchTotal = 0
        driver.hold(at: nil)
        if abs(total) < 0.05 {
            onToggle?()
        } else if let np = nowPlaying, let now = np.position(at: Date()) {
            onSeek?(now + SpinPhysics.seconds(forRotation: total, rpm: style.rpm))
        }
        renderBurst(isPlayingTrack ? 0 : 4.5)
    }

    // MARK: - Knob, sleeves, record swap

    private func turnKnob() {
        guard let knob = deckNode.childNode(withName: "knob", recursively: false) else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.25
        knob.eulerAngles.y += .pi / 2
        SCNTransaction.commit()
        renderBurst(0.4)
    }

    /// The sleeve's record lifts out, arcs over and drops onto the platter,
    /// then the album starts playing.
    private func putOnSleeve(_ index: Int) {
        guard sleeves.indices.contains(index), interaction.flyingSleeve == nil,
              sleevesNode.childNodes.indices.contains(index) else { return }
        let sleeve = sleeves[index]
        let source = sleevesNode.childNodes[index].worldPosition
        interaction.flyingSleeve = sleeve.id
        hoverCard.isHidden = true

        let disc = SCNCylinder(radius: 0.95, height: 0.014)
        disc.radialSegmentCount = 96
        let edge = Self.material(color: NSColor(white: 0.03, alpha: 1), roughness: 0.3)
        let top = SCNMaterial()
        top.lightingModel = .blinn
        top.specular.contents = NSColor(white: 0.35, alpha: 1)
        top.diffuse.contents = RecordRenderer.makeImage(diameterPixels: 600, artwork: sleeve.image)
        disc.materials = [edge, top, edge]
        let flyer = SCNNode(geometry: disc)
        flyer.position = SCNVector3(source.x, source.y + 0.05, source.z)
        root.addChildNode(flyer)

        let c = recordCenter
        let landing = SCNVector3(c.x, 0.08, c.z)
        let apex = SCNVector3((source.x + landing.x) / 2, 1.3, (source.z + landing.z) / 2)
        renderBurst(2.2)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let step = self.animateStep
            await step(0.38, .easeOut) {
                flyer.position = apex
                flyer.eulerAngles = SCNVector3(0.5, -1.4, 0.2)
            }
            await step(0.32, .easeIn) {
                flyer.position = SCNVector3(landing.x, landing.y + 0.12, landing.z)
                flyer.eulerAngles = SCNVector3(0, -2.6, 0)
            }
            await step(0.12, .easeOut) { flyer.position = landing }
            self.onPlaySleeve?(sleeve.track)
            try? await Task.sleep(for: .seconds(0.7))
            await step(0.35, .linear) { flyer.opacity = 0 }
            flyer.removeFromParentNode()
            self.interaction.flyingSleeve = nil
        }
    }

    /// One leg of an animation: commit the change, then wait it out.
    func animateStep(_ duration: Double, _ timing: CAMediaTimingFunctionName, _ change: () -> Void) async {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: timing)
        change()
        SCNTransaction.commit()
        try? await Task.sleep(for: .seconds(duration))
    }

    /// On a track change the old record lifts, the new one drops into place.
    func swapRecordAnimated() {
        let base = recordNode.position
        renderBurst(1)
        Task { @MainActor [weak self] in
            guard let self else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.18
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            self.recordNode.position = SCNVector3(base.x, base.y + 0.4, base.z)
            self.recordNode.opacity = 0.2
            SCNTransaction.commit()
            try? await Task.sleep(for: .seconds(0.18))
            self.applyRecordTexture()
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.3
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeIn)
            self.recordNode.position = base
            self.recordNode.opacity = 1
            SCNTransaction.commit()
        }
    }

    // MARK: - Album tint

    func applyTint(from artwork: NSImage?) {
        guard let light = tintLight.light else { return }
        guard let artwork, let color = Self.averageColor(artwork) else {
            light.intensity = 0
            return
        }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        // Grey or near-black covers would only add a white hotspot.
        guard s > 0.18 else {
            light.intensity = 0
            return
        }
        light.color = NSColor(hue: h, saturation: min(0.8, s * 1.2 + 0.1), brightness: max(0.8, b), alpha: 1)
        light.intensity = 70
        renderBurst(0.3)
    }

    static func averageColor(_ image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent),
        ]), let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8, colorSpace: nil)
        return NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                       blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }

    // MARK: - Rendering budget

    /// Draw continuously for a short while (an animation is running), then
    /// go back to drawing only on change unless the record is spinning.
    func renderBurst(_ seconds: Double) {
        let until = Date().addingTimeInterval(seconds)
        if until > interaction.burstUntil { interaction.burstUntil = until }
        rendersContinuously = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 0.05))
            guard let self, Date() >= self.interaction.burstUntil,
                  !self.isPlayingTrack, self.interaction.scratchAngle == nil else { return }
            self.rendersContinuously = false
        }
    }
}

/// A small dark card that follows the pointer.
final class HoverCardView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.06, alpha: 0.82).cgColor
        layer?.cornerRadius = 9
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        label.maximumNumberOfLines = 0
        label.preferredMaxLayoutWidth = 230
        label.lineBreakMode = .byWordWrapping
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(lines: [String], near point: NSPoint, in bounds: NSRect) {
        guard let first = lines.first else { isHidden = true; return }
        let text = NSMutableAttributedString(string: first, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        for line in lines.dropFirst() {
            text.append(NSAttributedString(string: "\n" + line, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor(white: 1, alpha: 0.72),
            ]))
        }
        label.attributedStringValue = text
        let size = label.sizeThatFits(NSSize(width: 230, height: 400))
        label.frame = NSRect(x: 10, y: 7, width: ceil(size.width), height: ceil(size.height))
        var origin = NSPoint(x: point.x + 16, y: point.y - size.height - 26)
        let width = size.width + 20, height = size.height + 14
        if origin.x + width > bounds.maxX - 4 { origin.x = point.x - width - 12 }
        if origin.y < bounds.minY + 4 { origin.y = point.y + 16 }
        origin.x = max(4, origin.x)
        origin.y = min(max(4, origin.y), bounds.maxY - height - 4)
        frame = NSRect(x: origin.x, y: origin.y, width: width, height: height)
        isHidden = false
    }
}
