import AppKit

/// Full-screen "aquarium": a crowd of crabs wandering, dancing, flying on jetpacks and
/// drifting down on parachutes. Any key, click or real mouse move ends it.
enum Screensaver {
    static let request = Notification.Name("com.local.claudepool.screensaver")
    private static var windows: [NSWindow] = []
    private static var timer: Timer?
    private static var monitors: [Any] = []
    private static var startedAt = 0.0
    private static var startMouse = NSPoint.zero

    static func start() {
        guard windows.isEmpty else { return }
        if SpriteLibrary.anims.isEmpty { SpriteLibrary.load() }
        startedAt = Date().timeIntervalSince1970
        startMouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let w = SaverWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .black
            w.isOpaque = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = SaverView(frame: NSRect(origin: .zero, size: screen.frame.size))
            w.setFrame(screen.frame, display: false)
            w.alphaValue = 0
            w.makeKeyAndOrderFront(nil)
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            for w in windows { w.animator().alphaValue = 1 }
        }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            for w in windows { (w.contentView as? SaverView)?.step() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let stopper: (NSEvent) -> Void = { e in
            if e.type == .mouseMoved {
                // ignore jitter and the first second
                guard Date().timeIntervalSince1970 - startedAt > 1 else { return }
                let m = NSEvent.mouseLocation
                guard hypot(m.x - startMouse.x, m.y - startMouse.y) > 60 else { return }
            }
            stop()
        }
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel]
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { stopper($0); return nil }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: stopper) { monitors.append(m) }
    }

    static func stop() {
        guard !windows.isEmpty else { return }
        timer?.invalidate(); timer = nil
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        let closing = windows
        windows = []
        NSCursor.unhide()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            for w in closing { w.animator().alphaValue = 0 }
        }, completionHandler: {
            for w in closing { w.orderOut(nil) }
        })
    }
}

private final class SaverWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class SaverView: NSView {
    override var isFlipped: Bool { true }

    private enum Mode { case walk, act, jet, chute }

    private final class Crab {
        var x: CGFloat = 0, y: CGFloat = 0        // feet
        var vx: CGFloat = 0, vy: CGFloat = 0
        var p: CGFloat = 3                         // pixel size (depth)
        var ground: CGFloat = 0
        var mode = Mode.walk
        var anim = "CrabWalking"
        var animStart = 0.0
        var until = 0.0
        var tx: CGFloat = 0, ty: CGFloat = 0       // jetpack target
        var rot: CGFloat = 0
        var phase = Double.random(in: 0...10)
    }

    private struct Bubble { var x: CGFloat; var y: CGFloat; var r: CGFloat; var v: CGFloat; var phase: Double }

    private var crabs: [Crab] = []
    private var bubbles: [Bubble] = []
    private var last = Date().timeIntervalSince1970
    private let acts = ["Waving", "DancingHappy", "Hula", "BreakDancing", "Laptop", "Sleeping", "Meditating",
                        "Thinking", "Lightbulb", "LookingAround", "Swaying", "Confetti", "Excited", "Jumping",
                        "Pointing", "Spark", "Desktop", "Dizzy"]

    override init(frame: NSRect) {
        super.init(frame: frame)
        let now = Date().timeIntervalSince1970
        let count = max(14, Int(frame.width * frame.height / 52_000))
        for i in 0..<count {
            let c = Crab()
            let depth = CGFloat(i) / CGFloat(count)            // far ones first, drawn behind
            c.p = 1.8 + depth * 3.4
            c.ground = frame.height * (0.62 + depth * 0.32)
            c.x = .random(in: 40...(frame.width - 40))
            if Bool.random() && i % 3 == 0 {
                c.mode = .chute
                c.y = .random(in: -200...(c.ground - 200))
                c.vy = 30 + c.p * 8
                c.anim = "Excited"
            } else {
                c.y = c.ground
                pickGround(c, now: now)
            }
            crabs.append(c)
        }
        for _ in 0..<40 {
            bubbles.append(Bubble(x: .random(in: 0...frame.width), y: .random(in: 0...frame.height),
                                  r: .random(in: 1.5...5), v: .random(in: 12...40), phase: .random(in: 0...6)))
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setAnim(_ c: Crab, _ name: String, now: Double) {
        guard SpriteLibrary.anims[name] != nil || name == "CrabWalking" else { return setAnim(c, "Excited", now: now) }
        if c.anim != name { c.anim = name; c.animStart = now }
    }

    /// Next thing to do on the ground: walk somewhere, perform, or take off.
    private func pickGround(_ c: Crab, now: Double) {
        let r = Double.random(in: 0...1)
        if r < 0.45 {
            c.mode = .walk
            let fast = Double.random(in: 0...1) < 0.25
            let dir: CGFloat = Bool.random() ? 1 : -1
            c.vx = dir * (fast ? 70 : 28) * c.p / 3
            setAnim(c, fast ? "Running" : "CrabWalking", now: now)
            c.until = now + .random(in: 2...6)
        } else if r < 0.85 {
            c.mode = .act
            c.vx = 0
            setAnim(c, acts.randomElement()!, now: now)
            c.until = now + .random(in: 3...8)
        } else {
            c.mode = .jet
            c.tx = .random(in: 60...(bounds.width - 60))
            c.ty = .random(in: bounds.height * 0.08...bounds.height * 0.45)
            c.vx = 0; c.vy = 0
            setAnim(c, "Excited", now: now)
            c.until = now + .random(in: 3...6)
        }
    }

    func step() {
        let now = Date().timeIntervalSince1970
        let dt = CGFloat(min(now - last, 0.1))
        last = now
        let w = bounds.width
        for c in crabs {
            switch c.mode {
            case .walk:
                c.x += c.vx * dt
                if c.x < 30 || c.x > w - 30 { c.vx = -c.vx; c.x = min(max(c.x, 30), w - 30) }
                if now > c.until { pickGround(c, now: now) }
            case .act:
                if now > c.until { pickGround(c, now: now) }
            case .jet:
                // steer toward the target with a little wobble
                let ax = (c.tx - c.x) * 0.9 - c.vx * 1.2
                let ay = (c.ty - c.y) * 0.9 - c.vy * 1.2
                c.vx += ax * dt; c.vy += ay * dt
                c.x += c.vx * dt
                c.y += c.vy * dt + CGFloat(sin(now * 5 + c.phase)) * 0.6
                c.rot = max(-0.3, min(0.3, c.vx / 600))
                if now > c.until || (abs(c.tx - c.x) < 12 && abs(c.ty - c.y) < 12) {
                    if Double.random(in: 0...1) < 0.35 {
                        c.tx = .random(in: 60...(w - 60))
                        c.ty = .random(in: bounds.height * 0.08...bounds.height * 0.5)
                        c.until = now + .random(in: 2...4)
                    } else {
                        c.mode = .chute
                        c.vy = 30 + c.p * 8
                        c.vx = .random(in: -15...15)
                    }
                }
            case .chute:
                c.y += c.vy * dt
                c.x += (c.vx + CGFloat(sin(now * 1.3 + c.phase)) * 18) * dt
                c.rot = CGFloat(sin(now * 1.3 + c.phase)) * 0.12
                if c.y >= c.ground {
                    c.y = c.ground; c.rot = 0
                    pickGround(c, now: now)
                }
            }
        }
        for i in bubbles.indices {
            bubbles[i].y -= bubbles[i].v * dt
            if bubbles[i].y < -10 { bubbles[i].y = bounds.height + 10; bubbles[i].x = .random(in: 0...w) }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let now = Date().timeIntervalSince1970
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let bg = CGGradient(colorsSpace: space, colors: [Palette.c(0x07131F), Palette.c(0x0E3442), Palette.c(0x1B5A63)] as CFArray,
                            locations: [0, 0.6, 1])!
        ctx.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 0, y: bounds.height), options: [])
        // soft light from above
        let glow = CGGradient(colorsSpace: space, colors: [Palette.c(0x7FD6D0, 0.16), Palette.c(0x7FD6D0, 0)] as CFArray,
                              locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: bounds.width * 0.3, y: 0), startRadius: 0,
                               endCenter: CGPoint(x: bounds.width * 0.3, y: 0), endRadius: bounds.width * 0.7, options: [])
        for b in bubbles {
            let x = b.x + CGFloat(sin(now * 1.2 + b.phase)) * 6
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.12))
            ctx.fill(CGRect(x: x.rounded(), y: b.y.rounded(), width: b.r.rounded() + 1, height: b.r.rounded() + 1))
        }
        ctx.interpolationQuality = .none
        for c in crabs.sorted(by: { $0.p < $1.p }) {
            ctx.saveGState()
            ctx.setAlpha(0.55 + 0.45 * min(1, (c.p - 1.8) / 3.4))
            if c.mode != .jet && c.mode != .chute || c.ground - c.y < 200 {
                let k = max(0.3, 1 - (c.ground - c.y) / 300)
                ctx.setFillColor(CGColor(gray: 0, alpha: 0.25 * k))
                ctx.fillEllipse(in: CGRect(x: c.x - 11 * c.p * k, y: c.ground - c.p, width: 22 * c.p * k, height: 2 * c.p))
            }
            if c.mode == .chute { DenView.drawParachute(ctx, x: c.x, y: c.y - 16 * c.p, rot: c.rot, p: c.p) }
            if c.mode == .jet { DenView.drawJetpack(ctx, x: c.x, feetY: c.y, now: now + c.phase, p: c.p) }
            if let anim = SpriteLibrary.anims[c.anim] {
                let t = now - c.animStart
                let img = c.anim == "Laptop" && SpriteLibrary.usingOriginal
                    ? anim.frame(at: t, loopStart: 18, loopEnd: 33) : anim.frame(at: t)
                let mirror = c.anim == "Running" && c.vx < 0
                ctx.translateBy(x: c.x, y: c.y)
                if c.rot != 0 {
                    ctx.translateBy(x: 0, y: -8 * c.p); ctx.rotate(by: c.rot); ctx.translateBy(x: 0, y: 8 * c.p)
                }
                ctx.scaleBy(x: mirror ? -c.p : c.p, y: c.p)
                ctx.translateBy(x: -anim.ax, y: -anim.ay + CGFloat(anim.h))
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: anim.w, height: anim.h))
            }
            ctx.restoreGState()
        }
    }
}
