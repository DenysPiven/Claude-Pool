import AppKit

/// Crabs over your own desktop: a crowd of them wandering, dancing, flying on jetpacks and
/// drifting down on parachutes. Toggled from the menu or `Claude-Pool screensaver`.
enum Screensaver {
    static let request = Notification.Name("com.local.claudepool.screensaver")
    private static var windows: [NSWindow] = []
    private static var timer: Timer?

    static var isRunning: Bool { !windows.isEmpty }

    static func toggle() { isRunning ? stop() : start() }

    /// Runs until turned off again: the crabs are click-through, so you keep working under them.
    static func start() {
        guard windows.isEmpty else { return }
        if SpriteLibrary.anims.isEmpty { SpriteLibrary.load() }
        for screen in NSScreen.screens {
            let w = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.backgroundColor = .clear
            w.isOpaque = false
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.contentView = SaverView(frame: NSRect(origin: .zero, size: screen.frame.size),
                                      floorInset: screen.visibleFrame.minY - screen.frame.minY)
            w.setFrame(screen.frame, display: false)
            w.alphaValue = 0
            w.orderFrontRegardless()
            windows.append(w)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            for w in windows { w.animator().alphaValue = 1 }
        }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            for w in windows {
                guard let v = w.contentView as? SaverView else { continue }
                v.step()
                // click-through everywhere except over a crab
                let pt = v.convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
                w.ignoresMouseEvents = !v.wantsMouse(at: pt)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    static func stop() {
        guard !windows.isEmpty else { return }
        timer?.invalidate(); timer = nil
        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            for w in closing { w.animator().alphaValue = 0 }
        }, completionHandler: {
            for w in closing { w.orderOut(nil) }
        })
    }
}

private final class SaverView: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private enum Mode { case walk, act, jet, fly, held }

    /// Same scale and physics as the crabs in the corner. `alt` and `vy` point up.
    private final class Crab {
        var x: CGFloat = 0, alt: CGFloat = 0
        var vx: CGFloat = 0, vy: CGFloat = 0
        var mode = Mode.walk
        var chute = false, chuteT = 0.0
        var anim = "CrabWalking", animStart = 0.0
        var until = 0.0, dizzyUntil = 0.0
        var tx: CGFloat = 0, talt: CGFloat = 0
        var rot: CGFloat = 0
        let phase = Double.random(in: 0...10)
    }

    private let p = DenView.s
    private let floorInset: CGFloat
    private var crabs: [Crab] = []
    private var last = Date().timeIntervalSince1970
    private var pressed: Crab?
    private var dragging = false
    private var pressPoint = CGPoint.zero
    private var grab = CGPoint.zero
    private var samples: [(t: Double, p: CGPoint)] = []
    private let acts = ["Waving", "DancingHappy", "Hula", "BreakDancing", "Laptop", "Sleeping", "Meditating",
                        "Thinking", "Lightbulb", "LookingAround", "Swaying", "Confetti", "Excited", "Jumping",
                        "Pointing", "Spark", "Desktop"]

    init(frame: NSRect, floorInset: CGFloat) {
        self.floorInset = floorInset
        super.init(frame: frame)
        let z = CGFloat(max(0.45, Settings.shared.zoom))
        setBoundsSize(NSSize(width: frame.width / z, height: frame.height / z))
        let now = Date().timeIntervalSince1970
        let count = max(8, Int(bounds.width / 110))
        for i in 0..<count {
            let c = Crab()
            c.x = 50 + (bounds.width - 100) * (CGFloat(i) + 0.5) / CGFloat(count)
            if i % 3 == 0 {
                c.mode = .fly; c.chute = true; c.chuteT = now
                c.alt = .random(in: 200...(bounds.height * 0.8)); c.vy = -95
            } else {
                pickGround(c, now: now)
            }
            crabs.append(c)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var ground: CGFloat { bounds.height - floorInset / (frame.width / bounds.width) - 8 }
    private func feetY(_ c: Crab) -> CGFloat { ground - c.alt }

    func wantsMouse(at pt: CGPoint) -> Bool { pressed != nil || crab(at: pt) != nil }

    private func crab(at pt: CGPoint) -> Crab? {
        crabs.reversed().first { c in
            let y = feetY(c)
            return CGRect(x: c.x - 12 * p, y: y - 18 * p, width: 24 * p, height: 18 * p + 4).contains(pt)
        }
    }

    private func setAnim(_ c: Crab, _ name: String, now: Double) {
        let n = SpriteLibrary.anims[name] != nil ? name : "Excited"
        if c.anim != n { c.anim = n; c.animStart = now }
    }

    /// Next thing to do on the floor: walk, perform, or take off on the jetpack.
    private func pickGround(_ c: Crab, now: Double) {
        c.alt = 0; c.vx = 0; c.vy = 0; c.rot = 0; c.chute = false
        let r = Double.random(in: 0...1)
        if r < 0.4 {
            c.mode = .walk
            let fast = Double.random(in: 0...1) < 0.25
            c.vx = (Bool.random() ? 1 : -1) * (fast ? 70 : 28)
            setAnim(c, fast ? "Running" : "CrabWalking", now: now)
            c.until = now + .random(in: 2...6)
        } else if r < 0.88 {
            c.mode = .act
            setAnim(c, acts.randomElement()!, now: now)
            c.until = now + .random(in: 4...9)
        } else {
            c.mode = .jet
            c.tx = .random(in: 60...(bounds.width - 60))
            c.talt = .random(in: bounds.height * 0.3...bounds.height * 0.8)
            setAnim(c, "Excited", now: now)
            c.until = now + .random(in: 3...6)
        }
    }

    func step() {
        let now = Date().timeIntervalSince1970
        let dt = CGFloat(min(now - last, 0.1))
        last = now
        for c in crabs {
            switch c.mode {
            case .held:
                break
            case .walk:
                c.x += c.vx * dt
                if c.x < 40 || c.x > bounds.width - 40 { c.vx = -c.vx; c.x = min(max(c.x, 40), bounds.width - 40) }
                if now > c.until { pickGround(c, now: now) }
            case .act:
                if now < c.dizzyUntil { setAnim(c, "Dizzy", now: now) }
                if now > c.until && now > c.dizzyUntil { pickGround(c, now: now) }
            case .jet:
                let wantVy = max(-200, min(340, (c.talt - c.alt) * 2.5))
                c.vy += (wantVy - c.vy) * min(1, dt * 4)
                let wantVx = max(-320, min(320, (c.tx - c.x) * 1.6))
                c.vx += (wantVx - c.vx) * min(1, dt * 3)
                c.rot = max(-0.25, min(0.25, -c.vx / 1400))
                c.x += c.vx * dt
                c.alt += c.vy * dt
                if now > c.until || (abs(c.tx - c.x) < 10 && abs(c.talt - c.alt) < 10) {
                    // engine off: open the parachute and come down
                    c.mode = .fly; c.chute = true; c.chuteT = now
                }
            case .fly:
                fly(c, dt: dt, now: now)
            }
        }
        needsDisplay = true
    }

    /// Thrown or falling: the same rules as the corner crabs.
    private func fly(_ c: Crab, dt: CGFloat, now: Double) {
        if !c.chute, c.vy < 0, c.alt > 50 { c.chute = true; c.chuteT = now }
        if c.chute {
            c.vx += (0 - c.vx) * min(1, dt * 1.5)
            c.vy += (-95 - c.vy) * min(1, dt * 4)
            c.rot = CGFloat(sin((now - c.chuteT) * 2.2)) * 0.12
        } else {
            c.vy -= DenView.gravity * dt
            c.rot += c.vx * dt * 0.006
        }
        c.x += c.vx * dt
        c.alt += c.vy * dt
        if c.x < 40 { c.x = 40; c.vx = abs(c.vx) * 0.4 }
        if c.x > bounds.width - 40 { c.x = bounds.width - 40; c.vx = -abs(c.vx) * 0.4 }
        let ceiling = ground - 60
        if c.alt > ceiling { c.alt = ceiling; c.vy = -abs(c.vy) * 0.3 }
        if c.alt <= 0 {
            let impact = -c.vy
            if !c.chute, impact > 300 {
                if impact > 1000 { c.dizzyUntil = now + 2.6 }
                c.alt = 0; c.vy = impact * 0.3; c.vx *= 0.6
                return
            }
            let dizzy = c.dizzyUntil
            pickGround(c, now: now)
            if now < dizzy { c.mode = .act; c.dizzyUntil = dizzy; c.until = dizzy; setAnim(c, "Dizzy", now: now) }
        }
    }

    // MARK: Mouse: click to make it jump, drag to carry, release to throw

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let c = crab(at: pt) else { return }
        pressed = c
        pressPoint = pt
        grab = CGPoint(x: pt.x - c.x, y: pt.y - feetY(c))
        samples = [(event.timestamp, pt)]
    }

    override func mouseDragged(with event: NSEvent) {
        guard let c = pressed else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if !dragging {
            guard hypot(pt.x - pressPoint.x, pt.y - pressPoint.y) > 4 else { return }
            dragging = true
            c.mode = .held; c.chute = false; c.dizzyUntil = 0
            setAnim(c, "Excited", now: Date().timeIntervalSince1970)
        }
        samples.append((event.timestamp, pt))
        while let f = samples.first, event.timestamp - f.t > 0.1, samples.count > 2 { samples.removeFirst() }
        let prevX = c.x
        c.x = min(max(pt.x - grab.x, 30), bounds.width - 30)
        c.alt = max(0, ground - (pt.y - grab.y))
        let target = max(-0.5, min(0.5, (c.x - prevX) * -0.03))
        c.rot += (target - c.rot) * 0.3
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; dragging = false; samples = [] }
        guard let c = pressed else { return }
        let now = Date().timeIntervalSince1970
        guard dragging else {
            // a poke: a happy hop
            if c.mode == .walk || c.mode == .act {
                c.mode = .act; c.vx = 0; setAnim(c, "JumpingHappy", now: now); c.until = now + 1.8
            }
            return
        }
        if let f = samples.first, let l = samples.last, l.t - f.t > 0.005 {
            let dt = CGFloat(l.t - f.t)
            c.vx = max(-900, min(900, (l.p.x - f.p.x) / dt * 0.45))
            c.vy = max(-900, min(1100, -(l.p.y - f.p.y) / dt * 0.45))
        } else {
            c.vx = 0; c.vy = 0
        }
        c.mode = .fly
        c.chute = false
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        ctx.interpolationQuality = .none
        let now = Date().timeIntervalSince1970
        for c in crabs {
            let y = feetY(c)
            ctx.saveGState()
            let k = max(0.3, 1 - c.alt / 500)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.22 * k))
            ctx.fillEllipse(in: CGRect(x: c.x - 34 * k, y: ground - 3, width: 68 * k, height: 6))
            let name = c.chute ? "Sleeping" : (c.mode == .fly ? "Excited" : c.anim)
            if c.chute { DenView.drawParachute(ctx, x: c.x, y: y - 16 * p, rot: c.rot) }
            if c.mode == .jet { DenView.drawJetpack(ctx, x: c.x, feetY: y, now: now + c.phase) }
            if let anim = SpriteLibrary.anims[name] {
                let t = now - c.animStart
                let img = name == "Laptop" && SpriteLibrary.usingOriginal
                    ? anim.frame(at: t, loopStart: 18, loopEnd: 33) : anim.frame(at: t)
                let mirror = name == "Running" && c.vx < 0
                ctx.translateBy(x: c.x, y: y)
                if c.rot != 0 {
                    ctx.translateBy(x: 0, y: -8 * p); ctx.rotate(by: c.rot); ctx.translateBy(x: 0, y: 8 * p)
                }
                ctx.scaleBy(x: mirror ? -p : p, y: p)
                ctx.translateBy(x: -anim.ax, y: -anim.ay + CGFloat(anim.h))
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: anim.w, height: anim.h))
            }
            ctx.restoreGState()
        }
    }
}
