import AppKit

enum Palette {
    static func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }
    static let body = c(0xD97757)
    static let shade = c(0xB9553A)
    static let light = c(0xF4A483)
    static let outline = c(0x3A1A10)
    static let eye = c(0xFFFFFF)
    static let pupil = c(0x000000)
    static let lid = c(0xA7B0BA)
    static let lidEdge = c(0x6C7680)
    static let base = c(0x41474F)
    static let logo = c(0xEAF6FF)
    static let gear = c(0x58A6FF)
    static let question = c(0xFFD447)
    static let done = c(0x6FE3A0)
    static let ink = c(0x1E1E1E)
}

/// Sparse pixel grid; rendered with a 1-pixel outline around the whole silhouette
/// so crabs stay readable on any wallpaper.
struct PixelCanvas {
    private(set) var px: [Int: CGColor] = [:]

    private static func key(_ x: Int, _ y: Int) -> Int { (y + 64) * 512 + (x + 64) }
    private static func xy(_ k: Int) -> (Int, Int) { (k % 512 - 64, k / 512 - 64) }

    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: CGColor) {
        guard w > 0, h > 0 else { return }
        for yy in y..<(y + h) { for xx in x..<(x + w) { px[Self.key(xx, yy)] = c } }
    }

    mutating func clear(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        guard w > 0, h > 0 else { return }
        for yy in y..<(y + h) { for xx in x..<(x + w) { px.removeValue(forKey: Self.key(xx, yy)) } }
    }

    func render(_ ctx: CGContext, ox: CGFloat, oy: CGFloat, p: CGFloat, outline: CGColor? = nil) {
        if let outline {
            ctx.setFillColor(outline)
            var seen = Set<Int>()
            for k in px.keys {
                let (x, y) = Self.xy(k)
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nk = Self.key(x + dx, y + dy)
                    if px[nk] == nil, seen.insert(nk).inserted {
                        ctx.fill(CGRect(x: ox + CGFloat(x + dx) * p, y: oy + CGFloat(y + dy) * p, width: p, height: p))
                    }
                }
            }
        }
        for (k, c) in px {
            let (x, y) = Self.xy(k)
            ctx.setFillColor(c)
            ctx.fill(CGRect(x: ox + CGFloat(x) * p, y: oy + CGFloat(y) * p, width: p, height: p))
        }
    }
}

enum Pose { case stand, walk, type, lean, think, wave, sleep }

/// The Claude Code mascot: a coral block with two slit eyes, side arms and four legs.
/// Grid is 18x10; (0,0) is top-left, the floor is y = 10.
enum CrabSprite {
    static let gridW = 18
    static let gridH = 10

    static func build(pose: Pose, t: Double, phase: Double, facing: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let tt = t + phase
        let blink = tt.truncatingRemainder(dividingBy: 4.3) < 0.13
        let sitting = pose == .type || pose == .lean
        let sleeping = pose == .sleep
        let drop = sleeping ? 1 : 0
        let B = Palette.body

        // Legs
        if !sitting {
            let f = pose == .walk ? Int(t * 8) % 2 : -1
            for (i, x) in [4, 6, 11, 13].enumerated() {
                let lifted = f >= 0 && (i % 2 == f)
                c.rect(x, 8 + drop, 1, lifted || sleeping ? 1 : 2, B)
            }
        }

        // Body
        c.rect(3, drop, 12, 8, B)

        // Arms
        var leftY = 4 + drop
        var rightY = 4 + drop
        switch pose {
        case .wave:
            let a = Int(tt * 5) % 2
            leftY = a == 0 ? 1 : 4
            rightY = a == 0 ? 4 : 1
        case .think:
            rightY = 1 + Int(tt * 3) % 2
        case .walk:
            leftY = 4 + Int(t * 8) % 2
            rightY = 5 - Int(t * 8) % 2
        case .type:
            let a = Int(tt * 9) % 2
            leftY = 5 + a
            rightY = 6 - a
        default:
            break
        }
        c.rect(1, leftY, 2, 2, B)
        c.rect(15, rightY, 2, 2, B)

        // Eyes: vertical slits
        let shift = pose == .walk ? (facing > 0 ? 1 : -1) : 0
        for ex in [5, 12] {
            let x = ex + shift
            if blink || sleeping {
                c.rect(x, 3 + drop, 1, 1, Palette.pupil)
            } else if pose == .lean {
                c.rect(x, 3, 1, 1, Palette.pupil)
            } else {
                c.rect(x, 2 + drop, 1, 2, Palette.pupil)
            }
        }

        // Laptop in front of a sitting crab
        if sitting {
            c.rect(4, 4, 10, 4, Palette.lid)
            c.rect(4, 4, 10, 1, Palette.lidEdge)
            let pulse = pose == .lean ? sin(t * 2) : sin(t * 6 + phase)
            c.rect(8, 5, 2, 2, pulse > 0 ? Palette.logo : Palette.lid)
            c.rect(0, 8, 18, 1, Palette.base)
            c.rect(1, 9, 16, 1, Palette.lidEdge)
        }
        return c
    }

    static func gear(t: Double) -> PixelCanvas {
        var c = PixelCanvas()
        c.rect(2, 2, 3, 3, Palette.gear)
        c.clear(3, 3, 1, 1)
        if Int(t * 4) % 2 == 0 {
            c.rect(3, 0, 1, 2, Palette.gear); c.rect(3, 5, 1, 2, Palette.gear)
            c.rect(0, 3, 2, 1, Palette.gear); c.rect(5, 3, 2, 1, Palette.gear)
        } else {
            c.rect(1, 1, 1, 1, Palette.gear); c.rect(5, 1, 1, 1, Palette.gear)
            c.rect(1, 5, 1, 1, Palette.gear); c.rect(5, 5, 1, 1, Palette.gear)
        }
        return c
    }

    /// Small template crab for the menu bar.
    static func menuIcon() -> NSImage {
        let canvas = build(pose: .stand, t: 1, phase: 0, facing: 1)
        let img = NSImage(size: NSSize(width: 18, height: 10), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            var mono = PixelCanvas()
            // flatten to one color, cut the eyes out so the shape reads at 16pt
            for (k, _) in canvas.px {
                let x = k % 512 - 64, y = k / 512 - 64
                mono.rect(x, y, 1, 1, CGColor(gray: 0, alpha: 1))
            }
            mono.clear(5, 2, 1, 2)
            mono.clear(12, 2, 1, 2)
            mono.render(ctx, ox: 0, oy: 0, p: 1, outline: nil)
            return true
        }
        img.isTemplate = true
        return img
    }
}
