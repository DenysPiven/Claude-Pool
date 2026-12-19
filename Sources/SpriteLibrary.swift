import Foundation
import CoreGraphics

/// One looping pixel animation, pre-rendered to images.
struct Anim {
    let w: Int
    let h: Int
    let fps: Double
    let frames: [CGImage]
    /// Anchor in sprite pixels: center-bottom of the body.
    let ax: CGFloat
    let ay: CGFloat
    /// Top of the drawn pixels across all frames, in sprite pixels.
    let top: CGFloat

    func frame(at t: Double) -> CGImage {
        frames[Int(max(0, t) * fps) % frames.count]
    }

    /// Plays frames [0, loopStart) once, then loops [loopStart, loopEnd).
    func frame(at t: Double, loopStart: Int, loopEnd: Int) -> CGImage {
        guard loopEnd <= frames.count, loopStart < loopEnd else { return frame(at: t) }
        let n = Int(max(0, t) * fps)
        return frames[n < loopStart ? n : loopStart + (n - loopStart) % (loopEnd - loopStart)]
    }

    /// Plays once every `period` seconds, holding the last frame in between.
    func frameOnce(at t: Double, period: Double) -> CGImage {
        let n = Int(max(0, t).truncatingRemainder(dividingBy: period) * fps)
        return frames[n < frames.count ? n : 0]
    }
}

/// Loads the mascot animations that ship inside the locally installed desktop app,
/// at runtime, so nothing is copied into this project. Falls back to a hand-drawn crab.
enum SpriteLibrary {
    private(set) static var anims: [String: Anim] = [:]
    private(set) static var usingOriginal = false

    static func load() {
        if let js = readEngineBundle() { anims = parse(js) }
        usingOriginal = ["Laptop", "CrabWalking", "Waving", "Thinking"].allSatisfy { anims[$0] != nil }
        if !usingOriginal { anims = fallback() }
    }

    static func get(_ name: String) -> Anim {
        anims[name] ?? anims["LookingAround"] ?? anims.values.first!
    }

    // MARK: asar reading

    private static func readEngineBundle() -> String? {
        let path = "/Applications/Claude.app/Contents/Resources/app.asar"
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        guard let head = try? fh.read(upToCount: 16), head.count == 16 else { return nil }
        let hb = [UInt8](head)
        func u32(_ o: Int) -> Int { Int(hb[o]) | Int(hb[o + 1]) << 8 | Int(hb[o + 2]) << 16 | Int(hb[o + 3]) << 24 }
        let dataBase = 8 + u32(4)
        let jsonLen = u32(12)
        guard jsonLen > 0, jsonLen < 64_000_000,
              let hj = try? fh.read(upToCount: jsonLen),
              let root = (try? JSONSerialization.jsonObject(with: hj)) as? [String: Any] else { return nil }

        var found: (Int, Int)?
        func walk(_ node: [String: Any]) {
            guard found == nil, let files = node["files"] as? [String: Any] else { return }
            for (name, v) in files {
                guard let v = v as? [String: Any] else { continue }
                if v["files"] != nil { walk(v) }
                else if name.hasPrefix("clawdQuestEngine"), name.hasSuffix(".js"),
                        let off = (v["offset"] as? String).flatMap({ Int($0) }),
                        let size = v["size"] as? Int {
                    found = (off, size)
                }
            }
        }
        walk(root)
        guard let (off, size) = found else { return nil }
        try? fh.seek(toOffset: UInt64(dataBase + off))
        guard let d = try? fh.read(upToCount: size) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: parsing

    private static func parse(_ js: String) -> [String: Anim] {
        let pattern = #"([A-Za-z]+):\{cat:"[^"]*",w:(\d+),h:(\d+),fps:(\d+),palette:\[([^\]]*)\],base:"([^"]*)",deltas:(\[[^\]]*\]|"[^"]*"\.split\("\("\)),a0:\[([^\]]*)\]"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let ns = js as NSString
        var out: [String: Anim] = [:]
        for m in re.matches(in: js, range: NSRange(location: 0, length: ns.length)) {
            func g(_ i: Int) -> String { ns.substring(with: m.range(at: i)) }
            guard let w = Int(g(2)), let h = Int(g(3)), let fps = Double(g(4)) else { continue }
            let palette = g(5).split(separator: ",").map { hexColor(String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))) }
            let base = g(6)
            guard base.count == w * h else { continue }
            let rawDeltas = g(7)
            let deltas: [String]
            if rawDeltas.hasPrefix("[") {
                let strRe = try! NSRegularExpression(pattern: #""([^"]*)""#)
                let rd = rawDeltas as NSString
                deltas = strRe.matches(in: rawDeltas, range: NSRange(location: 0, length: rd.length))
                    .map { rd.substring(with: $0.range(at: 1)) }
            } else {
                let body = rawDeltas.dropFirst()
                let end = body.range(of: "\".split")!.lowerBound
                deltas = body[..<end].components(separatedBy: "(")
            }
            let a0 = g(8).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }

            var cur = base.utf8.map { $0 == UInt8(ascii: ".") ? UInt8(255) : b36($0) }
            var raw: [[UInt8]] = [cur]
            for d in deltas {
                if !d.isEmpty {
                    for tok in d.split(separator: ",") {
                        let bytes = Array(tok.utf8)
                        guard bytes.count >= 2,
                              let pos = Int(String(decoding: bytes.dropLast(), as: UTF8.self), radix: 36),
                              pos < cur.count else { continue }
                        let last = bytes.last!
                        cur[pos] = last == UInt8(ascii: ".") ? 255 : b36(last)
                    }
                }
                raw.append(cur)
            }
            var top = CGFloat(h)
            for f in raw {
                if let i = f.firstIndex(where: { $0 != 255 }) { top = min(top, CGFloat(i / w)) }
            }
            let images = raw.compactMap { image(w: w, h: h, px: $0, palette: palette) }
            guard !images.isEmpty else { continue }
            let (ax, ay): (CGFloat, CGFloat) = a0.count == 4 && a0[2] > 0
                ? (CGFloat(a0[0] + a0[2] / 2), CGFloat(a0[1] + a0[3]))
                : (CGFloat(w) / 2, CGFloat(h))
            out[g(1)] = Anim(w: w, h: h, fps: fps, frames: images, ax: ax, ay: ay, top: top)

            // A calm sleeping pose: the standing frame with the eyes closed to a single line.
            if g(1) == "LookingAround", let first = raw.first {
                let dark = palette.firstIndex { Int($0.0) + Int($0.1) + Int($0.2) < 90 }
                let body = palette.firstIndex { $0 == (0xD9, 0x77, 0x57) } ?? palette.firstIndex { $0.0 > 0xD0 }
                if let dark, let body {
                    var px = first
                    for i in 0..<(w * (h - 1)) where px[i] == UInt8(dark) && first[i + w] == UInt8(dark) {
                        px[i] = UInt8(body)
                    }
                    if let img = image(w: w, h: h, px: px, palette: palette) {
                        out["Sleeping"] = Anim(w: w, h: h, fps: 1, frames: [img], ax: ax, ay: ay, top: top)
                    }
                }
            }
        }
        return out
    }

    private static func b36(_ c: UInt8) -> UInt8 {
        switch c {
        case 48...57: return c - 48
        case 97...122: return c - 87
        default: return 255
        }
    }

    private static func hexColor(_ s: String) -> (UInt8, UInt8, UInt8) {
        let v = UInt32(s.dropFirst(), radix: 16) ?? 0
        return (UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF))
    }

    private static func image(w: Int, h: Int, px: [UInt8], palette: [(UInt8, UInt8, UInt8)]) -> CGImage? {
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let c = Int(px[i])
            guard c != 255, c < palette.count else { continue }
            let (r, g, b) = palette[c]
            buf[i * 4] = r; buf[i * 4 + 1] = g; buf[i * 4 + 2] = b; buf[i * 4 + 3] = 255
        }
        return buf.withUnsafeMutableBytes { ptr -> CGImage? in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
    }

    // MARK: fallback

    private static func fallback() -> [String: Anim] {
        let map: [(String, Pose, Int)] = [
            ("Laptop", .type, 8), ("CrabWalking", .walk, 8), ("Thinking", .think, 8), ("Waving", .wave, 8),
            ("Meditating", .lean, 8), ("LookingAround", .stand, 24), ("Swaying", .sleep, 8), ("Sleeping", .sleep, 1),
            ("Excited", .wave, 8), ("Dizzy", .stand, 8),
        ]
        var out: [String: Anim] = [:]
        let w = CrabSprite.gridW, h = CrabSprite.gridH
        for (name, pose, n) in map {
            var frames: [CGImage] = []
            for i in 0..<n {
                let canvas = CrabSprite.build(pose: pose, t: Double(i) / 8, phase: 0, facing: 1)
                guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                ctx.translateBy(x: 0, y: CGFloat(h))
                ctx.scaleBy(x: 1, y: -1)
                canvas.render(ctx, ox: 0, oy: 0, p: 1)
                if let img = ctx.makeImage() { frames.append(img) }
            }
            out[name] = Anim(w: w, h: h, fps: 8, frames: frames, ax: CGFloat(w) / 2, ay: CGFloat(h), top: 0)
        }
        return out
    }
}
