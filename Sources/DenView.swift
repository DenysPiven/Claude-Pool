import AppKit

final class Actor {
    let key: String
    let seq: Int
    var info: CrabInfo
    var isLocal = true

    // position: x is the body center, alt is height above the floor
    var x: CGFloat
    var alt: CGFloat = 0
    var homeX: CGFloat = 0
    var row = 0
    var facing = -1
    var walking = false
    var leaving = false

    // physics
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var held = false
    var airborne = false
    var chute = false
    var chuteT: Double = 0
    var noChute = false
    /// Flying up to a higher floor on a jetpack (corner moved up).
    var jet = false
    /// Moving between corners: faster parachute, no bounce.
    var transit = false
    /// Last drawn feet position, to keep crabs in place when the layout moves.
    var screenY: CGFloat?
    var rot: CGFloat = 0
    var dizzyUntil: Double = 0

    // animation
    var animName = ""
    var animStart: Double = 0
    let spawnT: Double
    let pops: Bool
    let phase = Double.random(in: 0..<10)

    var hitRect: CGRect = .zero
    var drawRect: CGRect = .zero

    init(key: String, seq: Int, info: CrabInfo, x: CGFloat, now: Double, pops: Bool) {
        self.key = key; self.seq = seq; self.info = info; self.x = x; self.spawnT = now; self.pops = pops
    }

    var minis: Int { min(info.agents, 3) }
    var slotWidth: CGFloat { CGFloat(Settings.shared.spacing) }
    /// Beyond the max number of floors: not drawn, counted in "+N".
    var overflow = false
}

final class DenView: NSView {
    static let s: CGFloat = 3
    static let miniS: CGFloat = 1.25
    static var rowHeight: CGFloat { CGFloat(Settings.shared.floorHeight) }
    static let gravity: CGFloat = 2600

    var onOpen: ((CrabInfo) -> Void)?
    var onSeen: ((CrabInfo) -> Void)?
    var onRemove: ((CrabInfo) -> Void)?
    var onSettings: (() -> Void)?

    private(set) var actors: [String: Actor] = [:]
    private var seqCounter = 0
    private var populated = false
    private var multiHost = false
    private var lastDirty: CGRect = .zero
    private var tooltipRect: CGRect = .zero
    /// Crab under the cursor that is not interactive yet: drawn faded, clicks pass through.
    var ghost: Actor? {
        didSet { if ghost !== oldValue { setNeedsDisplay((oldValue?.drawRect ?? .zero).union(ghost?.drawRect ?? .zero)) } }
    }
    var hovered: Actor? {
        didSet { if hovered !== oldValue { setNeedsDisplay(tooltipRect.insetBy(dx: -4, dy: -4)) } }
    }

    // drag state
    private var pressed: Actor?
    private var pressPoint: CGPoint = .zero
    private var grabOffset: CGPoint = .zero
    private var samples: [(t: Double, p: CGPoint)] = []
    private(set) var isDragging = false

    private let font = NSFont(name: "Silom", size: 11) ?? .monospacedSystemFont(ofSize: 11, weight: .bold)
    private let bigFont = NSFont(name: "Silom", size: 15) ?? .monospacedSystemFont(ofSize: 15, weight: .heavy)
    private let tipTitle = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private let tipBody = NSFont.systemFont(ofSize: 11, weight: .regular)

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var cfg: Settings { Settings.shared }
    /// Settings offsets are in screen points; the view's bounds are scaled by `size`.
    private var sideInset: CGFloat { 8 + CGFloat(cfg.sideOffset / cfg.zoom) }
    private var edgeInset: CGFloat { CGFloat(cfg.edgeOffset / cfg.zoom) }
    private var isLeft: Bool { cfg.corner.isLeft }
    /// x for a distance measured from the chosen side edge.
    private func edgeX(_ d: CGFloat) -> CGFloat { isLeft ? sideInset + d : bounds.width - sideInset - d }
    private var offscreenX: CGFloat { isLeft ? -70 : bounds.width + 70 }
    private func isOffscreen(_ x: CGFloat) -> Bool { isLeft ? x < -60 : x > bounds.width + 60 }

    var floorY: CGFloat {
        if cfg.corner.isTop {
            let top = floors.map(\.row).max() ?? 0
            return 24 + edgeInset + 130 + CGFloat(top) * Self.rowHeight
        }
        return bounds.height - (cfg.showLabels ? 30 : 18) - edgeInset
    }
    var busy: Bool { isDragging || pressed != nil }

    // MARK: Model

    func setCrabs(_ crabs: [CrabInfo], localHost: String) {
        let now = Date().timeIntervalSince1970
        var present = Set<String>()
        for info in crabs {
            let key = info.host + ":" + info.id
            present.insert(key)
            if let a = actors[key] {
                a.info = info
                a.leaving = false
            } else {
                seqCounter += 1
                let a = Actor(key: key, seq: seqCounter, info: info,
                              x: populated ? offscreenX : 0, now: now, pops: !populated)
                a.isLocal = info.host == localHost
                actors[key] = a
            }
        }
        for (k, a) in actors where !present.contains(k) {
            a.leaving = true
            a.held = false
        }
        let before = "\(floors)\(overflowCount)"
        let cornerChanged = lastCorner != nil && lastCorner != cfg.corner
        lastCorner = cfg.corner
        layout(localHost: localHost)
        if cornerChanged { flyToNewHome(now: now) }
        if "\(floors)\(overflowCount)" != before { needsDisplay = true }
        if !populated {
            for a in actors.values { a.x = a.homeX }
            populated = true
        }
    }

    /// A small "house": a few crabs per floor, floors stacked up from the chosen corner.
    /// Every machine starts on a new floor.
    private var floors: [(row: Int, minX: CGFloat, maxX: CGFloat, label: String?)] = []

    private func layout(localHost: String) {
        let live = actors.values.filter { !$0.leaving }
        var byHost: [String: [Actor]] = [:]
        for a in live { byHost[a.info.host, default: []].append(a) }
        let hosts = byHost.keys.sorted { h1, h2 in
            if h1 == localHost { return true }
            if h2 == localHost { return false }
            return (byHost[h1]?.first?.info.hostName ?? h1) < (byHost[h2]?.first?.info.hostName ?? h2)
        }
        multiHost = hosts.count > 1
        floors = []
        let perFloor = max(1, cfg.perFloor)
        var row = 0
        for h in hosts {
            let list = (byHost[h] ?? []).sorted { $0.seq < $1.seq }
            var label: String? = h == localHost ? "this Mac" : (list.first?.info.hostName ?? "?")
            var dist: CGFloat = 0
            var count = 0
            func closeFloor() {
                let x0 = edgeX(0), x1 = edgeX(dist)
                floors.append((row, min(x0, x1), max(x0, x1), label))
            }
            for a in list {
                if count == perFloor {
                    closeFloor()
                    label = nil
                    row += 1
                    dist = 0
                    count = 0
                }
                a.row = row
                a.homeX = edgeX(dist + 70)
                dist += a.slotWidth
                count += 1
            }
            closeFloor()
            row += 1
        }
        let maxFloors = max(1, cfg.maxFloors)
        overflowCount = 0
        for a in live {
            a.overflow = a.row >= maxFloors
            if a.overflow { overflowCount += 1; a.hitRect = .zero; a.drawRect = .zero }
        }
        floors.removeAll { $0.row >= maxFloors }
    }
    private var overflowCount = 0
    private var lastCorner: Corner?

    /// The corner changed: every crab keeps its spot on screen and travels to its new floor:
    /// down on a parachute, up on a jetpack, sideways on foot.
    private func flyToNewHome(now: Double) {
        for a in actors.values where !a.leaving && !a.held {
            guard let y = a.screenY else { continue }
            let alt = floorY - y
            let ground = CGFloat(a.row) * Self.rowHeight
            a.vx = 0; a.vy = 0; a.rot = 0
            if alt > ground + 20 {
                a.airborne = true; a.alt = alt
                a.chute = true; a.chuteT = now + a.phase; a.transit = true; a.jet = false
            } else if alt < ground - 20 {
                a.airborne = true; a.alt = alt
                a.jet = true; a.chute = false; a.transit = true
            } else {
                a.airborne = false; a.alt = 0
            }
        }
    }

    private func drawFloors() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for f in floors {
            let y = floorY - CGFloat(f.row) * Self.rowHeight
            let minX = f.minX + (isLeft ? 0 : 14)
            let maxX = f.maxX - (isLeft ? 14 : 0)
            if f.row > 0, cfg.showShelves {
                ctx.setFillColor(CGColor(srgbRed: 0.35, green: 0.24, blue: 0.18, alpha: 0.85))
                ctx.fill(CGRect(x: minX, y: y, width: maxX - minX, height: 4))
                ctx.setFillColor(CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 0.9))
                ctx.fill(CGRect(x: minX, y: y, width: maxX - minX, height: 1))
            }
            if multiHost, let label = f.label {
                let font = NSFont(name: "Silom", size: 9) ?? self.font
                drawText(label, at: CGPoint(x: minX + 2, y: y + 5), font: font,
                         color: NSColor.white.withAlphaComponent(0.85), shadow: true)
            }
        }
    }

    // MARK: Simulation

    func tick(dt: Double) {
        let now = Date().timeIntervalSince1970
        let dtf = CGFloat(dt)
        for a in actors.values {
            if a.held { continue }
            if a.airborne {
                stepPhysics(a, dt: dtf, now: now)
                continue
            }
            // No wandering: crabs stay at their spot and only walk back to it.
            var target: CGFloat? = a.leaving ? offscreenX : a.homeX
            if now < a.dizzyUntil { target = nil }
            if let t = target, abs(t - a.x) > 1 {
                let dist = abs(t - a.x)
                let speed = 50 + min(dist, 400) * 0.6
                a.walking = true
                a.facing = t > a.x ? 1 : -1
                a.x += CGFloat(a.facing) * min(speed * dtf, dist)
            } else {
                a.walking = false
            }
        }
        for (k, a) in actors where a.leaving && isOffscreen(a.x) {
            actors.removeValue(forKey: k)
            if hovered === a { hovered = nil }
        }
        invalidate()
    }

    /// Thrown: a short flight, then a parachute carries the crab back to its spot.
    private func stepPhysics(_ a: Actor, dt: CGFloat, now: Double) {
        let ground = CGFloat(a.row) * Self.rowHeight
        if a.jet {
            // jetpack: climb to the floor, steer toward home, settle gently
            let wantVy = max(-200, min(340, (ground + 6 - a.alt) * 2.5 + 40))
            a.vy += (wantVy - a.vy) * min(1, dt * 4)
            let wantVx = max(-320, min(320, (a.homeX - a.x) * 1.6))
            a.vx += (wantVx - a.vx) * min(1, dt * 3)
            a.rot = max(-0.25, min(0.25, -a.vx / 1400))
            a.x += a.vx * dt
            a.alt += a.vy * dt
            if a.alt >= ground, abs(a.homeX - a.x) < 6 {
                a.airborne = false; a.jet = false; a.transit = false
                a.alt = 0; a.vx = 0; a.vy = 0; a.rot = 0; a.x = a.homeX
            }
            return
        }
        if !a.chute, !a.noChute, a.vy < 0, a.alt > ground + 50 { a.chute = true; a.chuteT = now }
        if a.chute {
            // drift toward home, sink slowly, sway a little
            let want = max(-260, min(260, (a.homeX - a.x) * 1.2))
            a.vx += (want - a.vx) * min(1, dt * 3)
            a.vy += ((a.transit ? -260 : -95) - a.vy) * min(1, dt * 4)
            a.rot = CGFloat(sin((now - a.chuteT) * 2.2)) * 0.12
        } else {
            a.vy -= Self.gravity * dt
            a.rot += a.vx * dt * 0.006
        }
        a.x += a.vx * dt
        a.alt += a.vy * dt
        let minX: CGFloat = 40, maxX = bounds.width - 40
        if a.x < minX { a.x = minX; a.vx = abs(a.vx) * 0.4 }
        if a.x > maxX { a.x = maxX; a.vx = -abs(a.vx) * 0.4 }
        let ceiling = floorY - 60
        if a.alt > ceiling { a.alt = ceiling; a.vy = -abs(a.vy) * 0.3 }
        if a.alt <= ground {
            let impact = -a.vy
            if !a.chute, impact > 1000 { a.dizzyUntil = now + 2.6 }
            if !a.chute, impact > 300 {
                a.alt = ground
                a.vy = impact * 0.3
                a.vx *= 0.6
                return
            }
            a.airborne = false
            a.chute = false
            a.noChute = false
            a.transit = false
            a.alt = 0
            a.vy = 0
            a.vx = 0
            a.rot = 0
        }
    }

    // MARK: Drawing

    private func animName(_ a: Actor, now: Double) -> String {
        if a.chute { return "Sleeping" }
        if a.held || a.airborne { return "Excited" }
        if now < a.dizzyUntil { return "Dizzy" }
        if a.walking { return "CrabWalking" }
        switch a.info.state {
        case .working: return "Laptop"
        case .background: return "Meditating"
        case .question: return "Thinking"
        case .done: return "Waving"
        case .idle: return "Sleeping"
        }
    }

    private func frameImage(_ anim: Anim, name: String, t: Double) -> CGImage {
        switch name {
        case "Laptop" where SpriteLibrary.usingOriginal:
            return anim.frame(at: t, loopStart: 18, loopEnd: 33)
        case "Waving":
            return anim.frameOnce(at: t, period: 15)
        default:
            return anim.frame(at: t)
        }
    }

    private func baseY(_ a: Actor) -> CGFloat {
        floorY - (a.held || a.airborne ? 0 : CGFloat(a.row) * Self.rowHeight)
    }

    private func invalidate() {
        var u = CGRect.null
        for a in actors.values { u = u.union(a.drawRect) }
        if hovered != nil { u = u.union(tooltipRect) }
        setNeedsDisplay(u.union(lastDirty).insetBy(dx: -6, dy: -6))
        lastDirty = u
    }

    private func drawAnim(_ ctx: CGContext, _ anim: Anim, image img: CGImage, x: CGFloat, y: CGFloat, scale: CGFloat, rot: CGFloat = 0, mirror: Bool = false) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        if rot != 0 {
            // spin around the body center, not the feet
            ctx.translateBy(x: 0, y: -8 * scale)
            ctx.rotate(by: rot)
            ctx.translateBy(x: 0, y: 8 * scale)
        }
        ctx.scaleBy(x: mirror ? -scale : scale, y: scale)
        ctx.translateBy(x: -anim.ax, y: -anim.ay + CGFloat(anim.h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: anim.w, height: anim.h))
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(dirtyRect)
        ctx.interpolationQuality = .none
        let now = Date().timeIntervalSince1970
        let s = Self.s

        drawFloors()
        if overflowCount > 0, let top = floors.max(by: { $0.row < $1.row }) {
            let y = floorY - CGFloat(top.row) * Self.rowHeight - 40
            let x = isLeft ? top.maxX + 6 : top.minX - 30
            drawText("+\(overflowCount)", at: CGPoint(x: x, y: y), font: bigFont, color: .white, shadow: true)
        }

        let ordered = actors.values.sorted { l, r in
            if l.held != r.held { return r.held }
            return (l.row, l.seq) > (r.row, r.seq)
        }
        for a in ordered where !a.overflow || a.held || a.airborne {
            let by = baseY(a)
            let ay = by - a.alt
            a.screenY = ay
            let name = animName(a, now: now)
            if name != a.animName { a.animName = name; a.animStart = now }
            let anim = SpriteLibrary.get(name)

            var hop: CGFloat = 0
            if name == "Waving" {
                let hp = (now - a.animStart).truncatingRemainder(dividingBy: 15)
                if hp < 0.3 { hop = CGFloat(sin(hp / 0.3 * .pi)) * 6 }
            }

            ctx.saveGState()
            if a === ghost { ctx.setAlpha(0.28) }
            if a.pops {
                let k = popScale(now - a.spawnT)
                ctx.translateBy(x: a.x, y: by)
                ctx.scaleBy(x: k, y: k)
                ctx.translateBy(x: -a.x, y: -by)
            }

            // shadow on the floor, shrinking with height
            let shadowK = max(0.3, 1 - a.alt / 500)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.22 * shadowK))
            ctx.fillEllipse(in: CGRect(x: a.x - 34 * shadowK, y: by - 3, width: 68 * shadowK, height: 6))

            let walkMirror = name == "CrabWalking" ? false : (name == "Excited" && a.vx < 0)
            if a.chute { Self.drawParachute(ctx, x: a.x, y: ay - 16 * s, rot: a.rot) }
            if a.jet { Self.drawJetpack(ctx, x: a.x, feetY: ay - hop, now: now) }
            let img = frameImage(anim, name: name, t: now - a.animStart)
            drawAnim(ctx, anim, image: img, x: a.x, y: ay - hop, scale: s, rot: a.rot, mirror: walkMirror)

            if cfg.showLabels, !a.held { drawTag(ctx, a, centerX: a.x + 4, topY: ay - hop + 5) }

            // subagents ride on the crab's back, so they never take extra floor space
            let showMinis = cfg.showSubagents && !a.walking && !a.held && !a.airborne && a.alt == 0
            let minis = showMinis ? a.minis : 0
            let backY = ay - hop - 16 * s + 1
            let laptop = SpriteLibrary.get("Laptop")
            for i in 0..<minis {
                let mx = a.x - 6 + (CGFloat(i) - CGFloat(minis - 1) / 2) * 30
                let mimg = frameImage(laptop, name: "Laptop", t: now - a.spawnT + a.phase + Double(i) * 0.7)
                drawAnim(ctx, laptop, image: mimg, x: mx, y: backY, scale: Self.miniS)
            }
            if a.info.agents > 3, minis > 0 {
                drawText("+\(a.info.agents - 3)", at: CGPoint(x: a.x + 40, y: backY - 18), font: font, color: .white, shadow: true)
            }
            let minisTop = minis > 0 ? backY - 16 * Self.miniS - 4 : CGFloat.infinity

            // overhead signs
            let headY = min(ay - hop - (anim.ay - anim.top) * s - 2, minisTop)
            let settled = !a.walking && !a.held && !a.airborne
            switch cfg.showBubbles ? a.info.state : nil {
            case .question where settled:
                let bob = CGFloat(sin(now * 4 + a.phase)) * 2
                drawBubble(text: "?", font: bigFont, bg: Palette.question, centerX: a.x + 4, bottomY: headY + bob)
            case .done where settled:
                drawBubble(text: "done!", font: font, bg: Palette.done, centerX: a.x + 4, bottomY: headY)
            case .background where settled:
                CrabSprite.gear(t: now).render(ctx, ox: a.x + 22, oy: headY - 14, p: 2)
            case .idle where settled && name == "Sleeping":
                drawZzz(x: a.x + 20, y: headY + 6, t: now + a.phase)
            default:
                break
            }
            ctx.restoreGState()

            let minX = a.x - 40
            let hitTop = min(ay - 16 * s - 8, minisTop)
            a.hitRect = CGRect(x: minX, y: hitTop, width: 80, height: ay + (cfg.showLabels ? 18 : 2) - hitTop)
            let top = min(headY - 44, ay - 160)
            // ay is below `by` while a crab flies up to a higher floor, so cover both (plus the smoke trail)
            let bottom = max(by, ay) + (a.jet ? 90 : 24)
            a.drawRect = CGRect(x: minX - 30, y: top, width: a.x + 110 - (minX - 30), height: bottom - top)
        }

        if let h = hovered, actors[h.key] != nil, !isDragging { drawTooltip(h) }
    }

    private let tagFont = NSFont(name: "Silom", size: 9) ?? .monospacedSystemFont(ofSize: 9, weight: .bold)

    /// Name tag under the crab's feet: one word on the chat's color.
    private func drawTag(_ ctx: CGContext, _ a: Actor, centerX: CGFloat, topY: CGFloat) {
        let word = ChatTags.word(a.info)
        let color = ChatTags.color(a.info.id)
        let lum = (color.components ?? [1, 1, 1]).prefix(3).enumerated()
            .reduce(CGFloat(0)) { $0 + $1.element * [0.299, 0.587, 0.114][$1.offset] }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: tagFont, .foregroundColor: lum > 0.55 ? NSColor(white: 0.1, alpha: 1) : NSColor.white,
        ]
        let size = (word as NSString).size(withAttributes: attrs)
        let r = CGRect(x: (centerX - size.width / 2 - 4).rounded(), y: topY.rounded(),
                       width: (size.width + 8).rounded(), height: 13)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.35))
        ctx.fill(r.offsetBy(dx: 1, dy: 1))
        ctx.setFillColor(color)
        ctx.fill(r)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.25))
        ctx.fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1))
        (word as NSString).draw(at: CGPoint(x: r.minX + 4, y: r.minY + 0.5), withAttributes: attrs)
    }

    /// Pixel jetpack strapped to the crab's back, with a flickering flame.
    static func drawJetpack(_ ctx: CGContext, x: CGFloat, feetY: CGFloat, now: Double, p: CGFloat = DenView.s) {
        let left = x - 11 * p, top = feetY - 13 * p
        ctx.setFillColor(CGColor(srgbRed: 0.42, green: 0.45, blue: 0.5, alpha: 1))
        ctx.fill(CGRect(x: left, y: top, width: 4 * p, height: 8 * p))
        ctx.setFillColor(CGColor(srgbRed: 0.62, green: 0.66, blue: 0.72, alpha: 1))
        ctx.fill(CGRect(x: left, y: top, width: 4 * p, height: p))
        ctx.fill(CGRect(x: left + p, y: top + 8 * p, width: 2 * p, height: p))
        let flick = Int(now * 18) % 3
        let flame = CGFloat(3 + flick)
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.55, blue: 0.15, alpha: 1))
        ctx.fill(CGRect(x: left + p * 0.5, y: top + 9 * p, width: 3 * p, height: flame * p))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.9, blue: 0.35, alpha: 1))
        ctx.fill(CGRect(x: left + p, y: top + 9 * p, width: 2 * p, height: (flame - 1.5) * p))
        // smoke puffs drifting down behind the flame
        for i in 0..<4 {
            let k = (now * 1.6 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1)
            let size = (2 + 3 * k) * Double(p)
            let cy = top + 14 * p + CGFloat(k) * 22 * p
            let cx = left + 2 * p + CGFloat(sin(Double(i) * 2.1 + now * 3)) * 2 * p
            ctx.setFillColor(CGColor(gray: 0.85, alpha: CGFloat(0.55 * (1 - k))))
            ctx.fill(CGRect(x: cx - CGFloat(size) / 2, y: cy, width: CGFloat(size), height: CGFloat(size)))
        }
    }

    /// Pixel parachute: striped canopy with strings down to the crab's arms.
    /// (x, y) is the top of the crab's body.
    static func drawParachute(_ ctx: CGContext, x: CGFloat, y: CGFloat, rot: CGFloat, p: CGFloat = DenView.s) {
        let coral = CGColor(srgbRed: 0.78, green: 0.38, blue: 0.25, alpha: 1)
        let cream = CGColor(srgbRed: 0.92, green: 0.86, blue: 0.73, alpha: 1)
        let rope = CGColor(gray: 0.55, alpha: 1)
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: rot)
        // canopy rows: half-width per row, from the top
        let rows: [Int] = [5, 8, 10, 12, 13, 14, 15, 15]
        let top: CGFloat = -19
        for (r, hw) in rows.enumerated() {
            for cx in -hw..<hw {
                let band = (cx + 15) * 5 / 30
                ctx.setFillColor(band % 2 == 0 ? coral : cream)
                ctx.fill(CGRect(x: CGFloat(cx) * p, y: (top + CGFloat(r)) * p, width: p, height: p))
            }
        }
        // scalloped hem
        ctx.setFillColor(coral)
        for cx in stride(from: -15, to: 15, by: 6) {
            ctx.fill(CGRect(x: CGFloat(cx) * p, y: (top + 8) * p, width: 4 * p, height: p))
        }
        // strings
        ctx.setFillColor(rope)
        let anchors: [(CGFloat, CGFloat)] = [(-14, -12), (-7, -10), (6, 9), (13, 11)]
        let startY = top + 9, endY: CGFloat = 5
        for (sx, ex) in anchors {
            let steps = Int(endY - startY)
            for k in 0...steps {
                let f = CGFloat(k) / CGFloat(steps)
                let px = (sx + (ex - sx) * f).rounded()
                ctx.fill(CGRect(x: px * p, y: (startY + CGFloat(k)) * p, width: p, height: p))
            }
        }
        ctx.restoreGState()
    }

    private func popScale(_ dt: Double) -> CGFloat {
        if dt >= 0.45 { return 1 }
        let x = dt / 0.45
        return CGFloat(1 + 2.70158 * pow(x - 1, 3) + 1.70158 * pow(x - 1, 2))
    }

    private func drawText(_ str: String, at pt: CGPoint, font: NSFont, color: NSColor, shadow: Bool = false) {
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if shadow {
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.8)
            sh.shadowOffset = NSSize(width: 1, height: -1)
            sh.shadowBlurRadius = 0
            attrs[.shadow] = sh
        }
        (str as NSString).draw(at: pt, withAttributes: attrs)
    }

    private func drawBubble(text: String, font: NSFont, bg: CGColor, centerX: CGFloat, bottomY: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(cgColor: Palette.ink)!]
        let size = (text as NSString).size(withAttributes: attrs)
        let w = max(size.width + 12, 22)
        let h = size.height + 4
        let r = CGRect(x: (centerX - w / 2).rounded(), y: (bottomY - h - 5).rounded(), width: w.rounded(), height: h.rounded())
        ctx.setShouldAntialias(false)
        ctx.setFillColor(Palette.outline)
        ctx.fill(r.insetBy(dx: 0, dy: 2)); ctx.fill(r.insetBy(dx: 2, dy: 0))
        ctx.fill(CGRect(x: r.midX - 4, y: r.maxY, width: 8, height: 3))
        ctx.fill(CGRect(x: r.midX - 2, y: r.maxY + 3, width: 4, height: 3))
        ctx.setFillColor(bg)
        let inner = r.insetBy(dx: 2, dy: 2)
        ctx.fill(inner.insetBy(dx: 0, dy: 1)); ctx.fill(inner.insetBy(dx: 1, dy: 0))
        ctx.fill(CGRect(x: r.midX - 2, y: r.maxY - 2, width: 4, height: 3))
        ctx.setShouldAntialias(true)
        (text as NSString).draw(at: CGPoint(x: r.midX - size.width / 2, y: r.minY + 2), withAttributes: attrs)
    }

    private func drawZzz(x: CGFloat, y: CGFloat, t: Double) {
        for i in 0..<2 {
            let k = (t * 0.5 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
            let fs: CGFloat = 9 + CGFloat(i) * 3
            let f = NSFont(name: "Silom", size: fs) ?? .boldSystemFont(ofSize: fs)
            drawText(i == 0 ? "z" : "Z", at: CGPoint(x: x + CGFloat(k) * 10 + CGFloat(i) * 6, y: y - 10 - CGFloat(k) * 18),
                     font: f, color: NSColor.white.withAlphaComponent(CGFloat(1 - k)), shadow: true)
        }
    }

    static func ago(_ t: Double) -> String {
        let s = Int(Date().timeIntervalSince1970 - t)
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }

    static func statusLine(_ i: CrabInfo) -> String {
        switch i.state {
        case .working: return "Working · " + (i.detail ?? "thinking")
        case .question: return "Needs you · " + (i.detail ?? "waiting for an answer")
        case .done: return "Done"
        case .background: return "Background · " + (i.detail ?? "running")
        case .idle: return i.detail ?? "Idle"
        }
    }

    private func drawTooltip(_ a: Actor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let i = a.info
        var lines: [(String, NSFont, NSColor)] = []
        lines.append((String(i.name.prefix(52)), tipTitle, .white))
        lines.append(("\(i.project) · \(a.isLocal ? "this Mac" : i.hostName)", tipBody, NSColor(white: 0.75, alpha: 1)))
        let stateColor: NSColor
        switch i.state {
        case .question: stateColor = NSColor(cgColor: Palette.question)!
        case .done: stateColor = NSColor(cgColor: Palette.done)!
        case .background: stateColor = NSColor(cgColor: Palette.gear)!
        default: stateColor = .white
        }
        lines.append((String((Self.statusLine(i) + " · " + Self.ago(i.since)).prefix(70)), tipBody, stateColor))
        if i.agents > 0 { lines.append(("\(i.agents) subagent\(i.agents == 1 ? "" : "s") running", tipBody, NSColor(white: 0.85, alpha: 1))) }
        lines.append((a.isLocal ? "click: open chat · drag: move · right-click: remove" : "on another Mac · drag: move · right-click: remove",
                      tipBody, NSColor(white: 0.55, alpha: 1)))

        var w: CGFloat = 0
        var h: CGFloat = 10
        for (str, f, _) in lines {
            let sz = (str as NSString).size(withAttributes: [.font: f])
            w = max(w, sz.width); h += sz.height + 1
        }
        w += 20
        var r = CGRect(x: a.x - w / 2, y: a.hitRect.minY - h - 34, width: w, height: h)
        r.origin.x = min(max(r.minX, 4), bounds.width - w - 4)
        r.origin.y = max(r.minY, 4)
        tooltipRect = r

        ctx.setShouldAntialias(true)
        let path = CGPath(roundedRect: r, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 0.94))
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(Palette.body)
        ctx.setLineWidth(1)
        ctx.strokePath()
        var y = r.minY + 5
        for (str, f, c) in lines {
            (str as NSString).draw(at: CGPoint(x: r.minX + 10, y: y), withAttributes: [.font: f, .foregroundColor: c])
            y += (str as NSString).size(withAttributes: [.font: f]).height + 1
        }
    }

    // MARK: Interaction

    func actor(at pt: CGPoint) -> Actor? {
        actors.values.filter { !$0.leaving && !$0.overflow && $0.hitRect.contains(pt) }
            .max { l, r in (l.held ? 1 : 0, -l.row, l.seq) < (r.held ? 1 : 0, -r.row, r.seq) }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let a = actor(at: pt) else { return }
        a.jet = false
        a.transit = false
        pressed = a
        pressPoint = pt
        grabOffset = CGPoint(x: pt.x - a.x, y: pt.y - (baseY(a) - a.alt))
        samples = [(event.timestamp, pt)]
    }

    override func mouseDragged(with event: NSEvent) {
        guard let a = pressed else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if !isDragging {
            guard hypot(pt.x - pressPoint.x, pt.y - pressPoint.y) > 4 else { return }
            isDragging = true
            hovered = nil
            // lift it out of its row onto the floor plane
            let anchorY = baseY(a) - a.alt
            a.held = true
            a.airborne = false
            a.walking = false
            a.alt = floorY - anchorY
            a.dizzyUntil = 0
        }
        samples.append((event.timestamp, pt))
        while let f = samples.first, event.timestamp - f.t > 0.1, samples.count > 2 { samples.removeFirst() }
        let prevX = a.x
        a.x = min(max(pt.x - grabOffset.x, 30), bounds.width - 30)
        a.alt = max(0, floorY - (pt.y - grabOffset.y))
        // dangle: tilt against the direction of motion
        let target = max(-0.5, min(0.5, (a.x - prevX) * -0.03))
        a.rot += (target - a.rot) * 0.3
        invalidate()
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; isDragging = false; samples = [] }
        guard let a = pressed else { return }
        if !isDragging {
            if a.isLocal { onOpen?(a.info) } else { onSeen?(a.info) }
            return
        }
        a.held = false
        if let f = samples.first, let l = samples.last, l.t - f.t > 0.005 {
            let dt = CGFloat(l.t - f.t)
            a.vx = max(-900, min(900, (l.p.x - f.p.x) / dt * 0.45))
            a.vy = max(-900, min(1100, -(l.p.y - f.p.y) / dt * 0.45))
        } else {
            a.vx = 0; a.vy = 0
        }
        a.airborne = true
        a.chute = false
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let a = actor(at: pt) else { return }
        let menu = NSMenu()
        let title = NSMenuItem(title: String(a.info.name.prefix(50)), action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())
        if a.isLocal {
            menu.addItem(ClosureItem("Open chat") { [weak self] in self?.onOpen?(a.info) })
        } else if a.info.state == .done {
            menu.addItem(ClosureItem("Mark as seen") { [weak self] in self?.onSeen?(a.info) })
        }
        menu.addItem(ClosureItem("Label…") { [weak self] in self?.editTag(a) })
        let colorItem = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        let colors = NSMenu()
        let current = ChatTags.colorIndex(a.info.id)
        for (i, c) in ChatTags.colors.enumerated() {
            let item = ClosureItem(c.name) { ChatTags.setColor(a.info.id, i) }
            item.image = Self.swatch(Palette.c(c.hex))
            item.state = i == current ? .on : .off
            colors.addItem(item)
        }
        colorItem.submenu = colors
        menu.addItem(colorItem)
        menu.addItem(ClosureItem("Settings…") { [weak self] in self?.onSettings?() })
        menu.addItem(.separator())
        menu.addItem(ClosureItem("Remove") { [weak self] in self?.onRemove?(a.info) })
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private static func swatch(_ color: CGColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            NSColor(cgColor: color)?.setFill()
            NSBezierPath(rect: r.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    private func editTag(_ a: Actor) {
        let alert = NSAlert()
        alert.messageText = "Label for this chat"
        alert.informativeText = String(a.info.name.prefix(80)) + "\n\nLeave empty to pick a word from the title."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = ChatTags.word(a.info)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let w = field.stringValue.trimmingCharacters(in: .whitespaces)
        ChatTags.setWord(a.info.id, w.isEmpty ? nil : String(w.prefix(12)))
    }

}

/// NSMenuItem that runs a closure.
final class ClosureItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, key: String = "", _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}
