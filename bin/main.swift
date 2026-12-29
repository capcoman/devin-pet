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

    // MARK: thinking dots — three dots pulsing in sequence near his head

    private var thinkingOn = false
    private var dots: [CAShapeLayer] = []

    func setThinking(_ on: Bool) {
        guard on != thinkingOn else { return }
        thinkingOn = on
        guard on else {
            for dot in dots {
                dot.removeAllAnimations()
                let out = CABasicAnimation(keyPath: "opacity")
                out.fromValue = dot.presentation()?.opacity ?? 1
                out.toValue = 0
                out.duration = 0.3
                out.fillMode = .forwards
                out.isRemovedOnCompletion = false
                dot.add(out, forKey: "fadeOut")
            }
            let old = dots
            dots.removeAll()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                old.forEach { $0.removeFromSuperlayer() }
            }
            return
        }
        let d = bounds.width * 0.05
        for i in 0..<3 {
            let dot = CAShapeLayer()
            dot.frame = bounds
            dot.path = CGPath(ellipseIn: CGRect(
                x: bounds.width * 0.68 + CGFloat(i) * d * 1.9,
                y: bounds.height * 0.86,
                width: d, height: d), transform: nil)
            dot.fillColor = NSColor.white.withAlphaComponent(0.95).cgColor
            dot.shadowColor = NSColor.black.withAlphaComponent(0.4).cgColor
            dot.shadowRadius = 2
            dot.shadowOpacity = 1
            dot.shadowOffset = .zero
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0.15
            a.toValue = 1
            a.duration = 0.8
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timeOffset = Double(i) * 0.27
            dot.add(a, forKey: "pulse")
            layer?.addSublayer(dot)
            dots.append(dot)
        }
    }

    // MARK: done check — green ✓ that pops in briefly at top-right

    func popCheck() {
        guard let layer else { return }
        let size = bounds.width * 0.30
        let group = CALayer()
        group.frame = CGRect(x: bounds.maxX - size - 4, y: bounds.maxY - size - 4,
                             width: size, height: size)

        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(origin: .zero, size: group.frame.size).insetBy(dx: 1, dy: 1),
                           transform: nil)
        ring.fillColor = NSColor.systemGreen.withAlphaComponent(0.92).cgColor

        let check = CAShapeLayer()
        let p = CGMutablePath()
        let u = size / 10
        p.move(to: CGPoint(x: 2.2 * u, y: 4.8 * u))
        p.addLine(to: CGPoint(x: 4.3 * u, y: 2.9 * u))
        p.addLine(to: CGPoint(x: 7.8 * u, y: 7.0 * u))
        check.path = p
        check.strokeColor = NSColor.white.cgColor
        check.lineWidth = u * 1.3
        check.lineCap = .round
        check.lineJoin = .round
        check.fillColor = nil

        group.addSublayer(ring)
        group.addSublayer(check)
        group.opacity = 0
        layer.addSublayer(group)

        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0, 1.2, 1.0]
        pop.keyTimes = [0, 0.6, 1]
        pop.duration = 0.35
        pop.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
                               CAMediaTimingFunction(name: .easeInEaseOut)]

        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = 1
        fadeIn.duration = 0.15
        fadeIn.fillMode = .forwards
        fadeIn.isRemovedOnCompletion = false

        group.add(pop, forKey: "pop")
        group.add(fadeIn, forKey: "fadeIn")

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) {
            let out = CABasicAnimation(keyPath: "opacity")
            out.fromValue = 1
            out.toValue = 0
            out.duration = 0.3
            out.fillMode = .forwards
            out.isRemovedOnCompletion = false
            group.add(out, forKey: "fadeOut")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            group.removeFromSuperlayer()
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
            plush.setThinking(false)
        case .working:
            plush.badge = nil
            plush.setThinking(true)
        case .attention:
            plush.badge = "❗"
            plush.setThinking(false)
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
        plush.setThinking(false)
        plush.popCheck()
        playSound("Hero")
    }

    func bye() {
        guard mood != .bye else { return }
        mood = .bye
        byeStartedAt = t
        plush.badge = "💤"
        plush.setThinking(false)
        playSound("Bottle")
        PetController.savePosition(panel.frame.origin)
    }

    // MARK: animation tick — phase accumulates continuously while
    // frequency/amplitude ease toward each mood's targets, so state
    // changes glide instead of snapping.

    private var rotPhase = 0.0
    private var yPhase = 0.0
    private var rotF: CGFloat = 0.55, rotA: CGFloat = 0.02
    private var yF: CGFloat = 0.8, yA: CGFloat = 1.5
    private var pulseA: CGFloat = 0

    private func tick() {
        let dt = 1.0 / 30
        t += dt
        playingSounds.removeAll { !$0.isPlaying }

        if mood == .celebrate, t > celebrateUntil { setMood(.idle) }

        // per-mood targets
        var tRotF: CGFloat = 0.55, tRotA: CGFloat = 0.02
        var tyF: CGFloat = 0.8, tyA: CGFloat = 1.5
        var tPulse: CGFloat = 0
        switch mood {
        case .idle:
            break // barely-there breathing — should not pull the eye
        case .working:
            // barely-there sway — the dots carry the signal
            tRotF = 4;   tRotA = 0.04
            tyF = 4;     tyA = 1.5
        case .attention:
            tRotF = 11;  tRotA = 0.10
            tyF = 11;    tyA = 7
        case .celebrate:
            // small slow happy shake
            tRotF = 5.5; tRotA = 0.06
            tyF = 2.75;  tyA = 3
            tPulse = 0.02
        case .bye:
            break // overridden below
        }

        // ease toward targets (~0.5s settle)
        let k: CGFloat = 0.06
        rotF += (tRotF - rotF) * k
        rotA += (tRotA - rotA) * k
        yF += (tyF - yF) * k
        yA += (tyA - yA) * k
        pulseA += (tPulse - pulseA) * k

        rotPhase += Double(rotF) * dt
        yPhase += Double(yF) * dt

        var y = abs(CGFloat(sin(yPhase))) * yA
        var rot = CGFloat(sin(rotPhase)) * rotA
        var sx: CGFloat = 1
        var sy: CGFloat = 1
        let pulse = CGFloat(sin(rotPhase)) * pulseA
        sx += pulse
        sy += pulse

        if mood == .bye {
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
