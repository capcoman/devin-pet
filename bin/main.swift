import AppKit
import Foundation

// MARK: - Paths (resolved relative to the executable, so the plugin is portable)

private let binDir: URL = {
    let arg0 = CommandLine.arguments[0]
    let url = arg0.hasPrefix("/")
        ? URL(fileURLWithPath: arg0)
        : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(arg0)
    return url.resolvingSymlinksInPath().deletingLastPathComponent()
}()
private let stateDir = binDir.deletingLastPathComponent().appendingPathComponent("state")
private let stateFile = stateDir.appendingPathComponent("state")
private let sessionsDir = stateDir.appendingPathComponent("sessions")
private let posFile = stateDir.appendingPathComponent("pos")
private let spriteIndexFile = stateDir.appendingPathComponent("sprite")

// MARK: - Sounds

private var playingSounds: [NSSound] = []

private func playSound(_ name: String) {
    guard let s = NSSound(named: NSSound.Name(name)) else { return }
    playingSounds.append(s)
    s.play()
}

// MARK: - Plush drawing (the real Devin mascot sprite + overlays)

private final class PlushView: NSView {
    var badge: String? = nil { didSet { needsDisplay = true } }

    private static let sprites: [NSImage] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: binDir.path)) ?? []
        return files.filter { $0.hasPrefix("plush") && $0.hasSuffix(".png") }
            .sorted()
            .compactMap { NSImage(contentsOfFile: binDir.appendingPathComponent($0).path) }
    }()

    private var spriteIndex = 0
    private var sprite: NSImage?

    func nextSprite() {
        guard !PlushView.sprites.isEmpty else { return }
        spriteIndex = (spriteIndex + 1) % PlushView.sprites.count
        sprite = PlushView.sprites[spriteIndex]
        try? "\(spriteIndex)".write(to: spriteIndexFile, atomically: true, encoding: .utf8)
        needsDisplay = true
    }

    override init(frame f: NSRect) {
        super.init(frame: f)
        wantsLayer = true
        if !PlushView.sprites.isEmpty {
            let saved = (try? String(contentsOf: spriteIndexFile, encoding: .utf8))
                .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            spriteIndex = max(0, min(saved, PlushView.sprites.count - 1))
            sprite = PlushView.sprites[spriteIndex]
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        // margin around the sprite so rotation/bounce never clips against window edges
        let canvas = b.insetBy(dx: 14, dy: 14)
        if let img = sprite {
            // aspect-fit, centered
            let ar = img.size.width / img.size.height
            var r = canvas
            if canvas.width / canvas.height > ar { r.size.width = canvas.height * ar } else { r.size.height = canvas.width / ar }
            r.origin.x = canvas.midX - r.width / 2
            r.origin.y = canvas.midY - r.height / 2
            img.draw(in: r)
        } else {
            // fallback if no sprite loaded — never render invisible
            let s = NSAttributedString(string: "🧸",
                attributes: [.font: NSFont.systemFont(ofSize: b.width * 0.6)])
            s.draw(at: NSPoint(x: b.midX - b.width * 0.3, y: b.midY - b.height * 0.3))
        }

        // status badge, bottom-right
        if let badge {
            let s = NSAttributedString(string: badge,
                attributes: [.font: NSFont.systemFont(ofSize: b.width * 0.26)])
            s.draw(at: NSPoint(x: b.maxX - b.width * 0.32, y: b.height * 0.03))
        }
    }
}


// MARK: - Panel (draggable, non-activating, quits on right-click)

private final class PetPanel: NSPanel {
    var dragOffset = NSPoint.zero
    var onMoved: (() -> Void)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func mouseDown(with event: NSEvent) {
        dragOffset = event.locationInWindow
    }
    override func mouseDragged(with event: NSEvent) {
        let loc = NSEvent.mouseLocation
        setFrameOrigin(NSPoint(x: loc.x - dragOffset.x, y: loc.y - dragOffset.y))
    }
    override func mouseUp(with event: NSEvent) {
        onMoved?()
    }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu(title: "Devin Pet")
        menu.addItem(withTitle: "Devin Pet", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        let swap = menu.addItem(withTitle: "Switch plush", action: #selector(switchPlush), keyEquivalent: "")
        swap.target = self
        let bye = menu.addItem(withTitle: "Tuck away", action: #selector(tuckAway), keyEquivalent: "")
        bye.target = self
        menu.popUp(positioning: nil, at: event.locationInWindow, in: contentView)
    }
    @objc private func tuckAway() { PetController.shared.bye() }
    @objc private func switchPlush() { PetController.shared.plush.nextSprite() }
}

// MARK: - Controller

private enum Mood { case idle, working, attention, celebrate, bye }

private final class PetController {
    static let shared = PetController()

    let panel: PetPanel
    let plush: PlushView
    var mood: Mood = .idle
    var t: TimeInterval = 0
    var celebrateUntil: TimeInterval = 0
    var byeStartedAt: TimeInterval = 0
    var lastSig = ""

    init() {
        let size = NSSize(width: 106, height: 131)
        panel = PetPanel(contentRect: NSRect(origin: PetController.savedOrigin(), size: size),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary,
                                    .fullScreenAuxiliary, .ignoresCycle]

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        plush = PlushView(frame: NSRect(origin: .zero, size: size))
        container.addSubview(plush)
        panel.contentView = container
        panel.onMoved = { [panel] in PetController.savePosition(panel.frame.origin) }

        plush.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        plush.layer?.position = CGPoint(x: size.width / 2, y: size.height / 2)
    }

    static func savedOrigin() -> NSPoint {
        if let s = try? String(contentsOf: posFile, encoding: .utf8),
           let p = NSPointFromString(s) as NSPoint? {
            return p
        }
        let scr = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: scr.maxX - 170, y: scr.minY + 40)
    }

    static func savePosition(_ p: NSPoint) {
        try? NSStringFromPoint(p).write(to: posFile, atomically: true, encoding: .utf8)
    }

    func run() {
        panel.orderFrontRegardless()
        playSound("Purr")
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.tick()
        }
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    // MARK: state polling

    private func sessionsCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: sessionsDir.path))?
            .filter { !$0.hasPrefix(".") }.count ?? 0
    }

    private func poll() {
        // last session closed -> tuck away
        if sessionsCount() == 0, mood != .bye { bye(); return }

        let content = ((try? String(contentsOf: stateFile, encoding: .utf8)) ?? "idle")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mtime = ((try? FileManager.default.attributesOfItem(atPath: stateFile.path))?[.modificationDate]
                     as? Date)?.timeIntervalSince1970 ?? 0
        let sig = "\(content)|\(mtime)"
        guard sig != lastSig else { return }
        lastSig = sig

        switch content {
        case "working": setMood(.working)
        case "done": celebrate()
        case "attention": setMood(.attention)
        default: setMood(.idle)
        }
    }

    private func setMood(_ m: Mood) {
        guard mood != .bye else { return }
        mood = m
        switch m {
        case .idle:
            plush.badge = nil
        case .working:
            plush.badge = nil
        case .attention:
            plush.badge = "❗"
            playSound("Ping")
        case .celebrate, .bye:
            break
        }
    }

    private func celebrate() {
        guard mood != .bye else { return }
        mood = .celebrate
        celebrateUntil = t + 2.2
        plush.badge = nil
        playSound("Hero")
    }

    func bye() {
        guard mood != .bye else { return }
        mood = .bye
        byeStartedAt = t
        plush.badge = "💤"
        playSound("Bottle")
        PetController.savePosition(panel.frame.origin)
    }

    // MARK: animation tick

    private func tick() {
        t += 1.0 / 30
        playingSounds.removeAll { !$0.isPlaying }

        if mood == .celebrate, t > celebrateUntil { setMood(.idle) }

        var y: CGFloat = 0
        var rot: CGFloat = 0
        var sx: CGFloat = 1
        var sy: CGFloat = 1

        switch mood {
        case .idle:
            // barely-there breathing — should not pull the eye
            y = CGFloat(sin(t * 0.8)) * 1.5
            rot = CGFloat(sin(t * 0.55)) * 0.02
        case .working:
            rot = CGFloat(sin(t * 9)) * 0.13
            y = abs(CGFloat(sin(t * 9))) * 4
        case .attention:
            y = abs(CGFloat(sin(t * 11))) * 7
            rot = CGFloat(sin(t * 11)) * 0.10
        case .celebrate:
            // small slow happy shake
            rot = CGFloat(sin(t * 5.5)) * 0.06
            y = abs(CGFloat(sin(t * 2.75))) * 3
            let pulse = CGFloat(sin(t * 5.5)) * 0.02
            sx = 1 + pulse
            sy = 1 + pulse
        case .bye:
            let d = t - byeStartedAt
            y = -CGFloat(d) * 110
            rot = CGFloat(sin(t * 10)) * 0.20
            if d > 1.4 {
                NSApp.terminate(nil)
                return
            }
        }

        var tr = CGAffineTransform.identity
        tr = tr.translatedBy(x: 0, y: y)
        tr = tr.rotated(by: rot)
        tr = tr.scaledBy(x: sx, y: sy)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plush.layer?.setAffineTransform(tr)
        CATransaction.commit()
    }
}

// MARK: - App entry

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
PetController.shared.run()
app.run()
