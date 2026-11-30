import AppKit
import SceneKit

/// A scripted walk through every 3D interaction, for checking changes
/// without touching the real mouse. Run with
/// `SPINDLE_DEMO=1 SPINDLE_SELFTEST=<folder>`: Spindle feeds synthetic mouse
/// events straight to the scene view and saves a capture of its window after
/// each step, then quits.
@MainActor
enum SelfTest {
    static var outputFolder: URL? {
        ProcessInfo.processInfo.environment["SPINDLE_SELFTEST"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func run(on view: SceneTurntableView) {
        guard let folder = outputFolder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            let walkthrough = Walkthrough(view: view, folder: folder)
            await walkthrough.perform()
            NSApp.terminate(nil)
        }
    }
}

@MainActor
private final class Walkthrough {
    let view: SceneTurntableView
    let folder: URL
    private var log: [String] = []

    init(view: SceneTurntableView, folder: URL) {
        self.view = view
        self.folder = folder
    }

    func perform() async {
        let record = point(of: view.recordNode)
        let head = point(of: view.armParts.childNodes.first { ($0.geometry as? SCNBox)?.width == 0.085 } ?? view.armNode)
        let knob = point(of: view.deckNode.childNode(withName: "knob", recursively: false) ?? view.deckNode)
        let sleeve0 = point(of: view.sleevesNode.childNodes.first ?? view.sleevesNode)
        let lastSleeve = point(of: view.sleevesNode.childNodes.last ?? view.sleevesNode)
        let empty = NSPoint(x: 12, y: view.bounds.height - 12)

        await step("01-hover-record") { send(.mouseMoved, record) }
        await step("02-hover-sleeve") { send(.mouseMoved, sleeve0) }
        await step("03-hover-tonearm") { send(.mouseMoved, head) }
        await step("04-hover-knob") { send(.mouseMoved, knob) }

        // Carry the arm in to the middle of the record.
        send(.leftMouseDown, head)
        // Aim the stylus 40% of the way through the song.
        let stylus = view.geometry.stylus(at: view.geometry.playingAngle(progress: 0.4))
        let c = view.recordCenter
        let aim = view.projectPoint(SCNVector3(c.x + CGFloat(stylus.x), 0.17, c.z - CGFloat(stylus.y)))
        let target = NSPoint(x: aim.x, y: aim.y)
        for i in 1...10 {
            let t = CGFloat(i) / 10
            send(.leftMouseDragged, NSPoint(x: head.x + (target.x - head.x) * t, y: head.y + (target.y - head.y) * t))
            try? await Task.sleep(for: .milliseconds(30))
        }
        await step("05-dragging-tonearm") {}
        await step("06-dropped-tonearm", wait: 1.2) { send(.leftMouseUp, target) }

        // Scratch: grab the record near its edge and pull it round.
        let radius = abs(head.x - record.x) * 0.35
        send(.leftMouseDown, NSPoint(x: record.x, y: record.y + radius))
        for i in 1...12 {
            let a = CGFloat.pi / 2 - CGFloat(i) * 0.12
            send(.leftMouseDragged, NSPoint(x: record.x + radius * cos(a), y: record.y + radius * sin(a)))
            try? await Task.sleep(for: .milliseconds(25))
        }
        await step("07-scratching") {}
        await step("08-released-scratch", wait: 1) {
            send(.leftMouseUp, NSPoint(x: record.x + radius * cos(0.1), y: record.y + radius * sin(0.1)))
        }

        // A real click on the record wobbles a pixel between down and up.
        // It must toggle playback and leave the record free to spin.
        await step("08b-clicked-record-with-jiggle", wait: 1) {
            send(.leftMouseDown, record)
            send(.leftMouseDragged, NSPoint(x: record.x + 1, y: record.y - 1))
            send(.leftMouseUp, NSPoint(x: record.x + 1, y: record.y - 1))
        }
        await step("08c-clicked-record-again", wait: 1) {
            send(.leftMouseDown, record)
            send(.leftMouseDragged, NSPoint(x: record.x - 1, y: record.y + 1))
            send(.leftMouseUp, NSPoint(x: record.x - 1, y: record.y + 1))
        }

        await step("09-clicked-knob") {
            send(.leftMouseDown, knob)
            send(.leftMouseUp, knob)
        }

        send(.leftMouseDown, lastSleeve)
        send(.leftMouseUp, lastSleeve)
        await step("10-sleeve-flying", wait: 0.45) {}
        await step("11-sleeve-landed", wait: 1.6) {}

        await step("12-top-down", wait: 1.2) {
            send(.leftMouseDown, empty, clicks: 2)
            send(.leftMouseUp, empty, clicks: 2)
        }
        await step("13-back-to-angle", wait: 1.2) {
            send(.leftMouseDown, empty, clicks: 2)
            send(.leftMouseUp, empty, clicks: 2)
        }
        await step("14-mouse-left", wait: 1) { send(.mouseExited, empty) }
        try? log.joined(separator: "\n").write(to: folder.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
    }

    private func point(of node: SCNNode) -> NSPoint {
        let p = view.projectPoint(node.worldPosition)
        return NSPoint(x: p.x, y: p.y)
    }

    private func send(_ type: NSEvent.EventType, _ point: NSPoint, clicks: Int = 1) {
        guard let window = view.window else { return }
        let location = view.convert(point, to: nil)
        if type == .mouseExited {
            view.mouseExited(with: NSEvent.enterExitEvent(with: .mouseExited, location: location, modifierFlags: [],
                                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                         eventNumber: 0, trackingNumber: 0, userData: nil)!)
            return
        }
        guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: clicks, pressure: 1) else { return }
        // Clicks and drags go through the window, like real ones: hit testing,
        // first-mouse handling and drag routing all run. Moves come from the
        // tracking area in real use, so they go straight to the view.
        if type == .mouseMoved {
            view.mouseMoved(with: event)
        } else {
            window.sendEvent(event)
        }
    }

    private func step(_ name: String, wait: Double = 0.6, _ action: () -> Void) async {
        action()
        try? await Task.sleep(for: .seconds(wait))
        guard let number = view.window?.windowNumber else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l", "\(number)", folder.appendingPathComponent("\(name).png").path]
        try? task.run()
        task.waitUntilExit()
        let position = view.nowPlaying?.position(at: Date()).map { String(format: "%.1f", $0) } ?? "-"
        log.append("\(name): card=\(view.hoverCard.isHidden ? "hidden" : "shown") topDown=\(view.topDown) track=\(view.nowPlaying?.title ?? "-") position=\(position) playing=\(view.nowPlaying?.isPlaying ?? false) rpm=\(view.style.rpm) held=\(view.driver.isHeld) continuous=\(view.rendersContinuously)")
    }
}
