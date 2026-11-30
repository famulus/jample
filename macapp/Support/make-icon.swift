// Draws the app icon into an .iconset folder for iconutil: four diagonal stripes (rust, red,
// orange, gold) across light maple, after the retro wood look of the web UI.
//   swift Support/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
}

/// Fixed-seed generator so every size gets the same grain.
struct LCG {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(state >> 11) / CGFloat(1 << 53)
    }
}

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: the tile is ~80% of the canvas.
    let inset = s * 0.1
    let t = s - 2 * inset
    let tile = NSRect(x: inset, y: inset, width: t, height: t)
    NSBezierPath(roundedRect: tile, xRadius: t * 0.22, yRadius: t * 0.22).addClip()

    // Maple: a warm base, slightly darker to the right, with fine wavy vertical grain.
    NSGradient(starting: rgb(233, 204, 148), ending: rgb(225, 194, 138))!.draw(in: tile, angle: 0)
    if px >= 64 {   // grain is only noise at small sizes
        var rng = LCG(state: 7)
        for _ in 0..<70 {
            let x0 = inset + rng.next() * t
            let width = max(1, (0.001 + rng.next() * 0.004) * t)
            let alpha = 0.05 + rng.next() * 0.12
            let amp = rng.next() * 0.015 * t
            let phase = rng.next() * 2 * .pi
            let freq = 1 + rng.next() * 2
            let path = NSBezierPath()
            for k in 0...40 {
                let f = CGFloat(k) / 40
                let p = NSPoint(x: x0 + amp * sin(phase + freq * 2 * .pi * f), y: inset + t * f)
                if k == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.lineWidth = width
            rgb(180, 130, 70, alpha).setStroke()
            path.stroke()
        }
    }

    // Stripes run bottom-left to top-right. In a frame rotated 45° about the tile's centre, each
    // is a horizontal band; the darkest sits furthest up-left. Band width and offset are in tile units.
    let colors = [rgb(163, 51, 23), rgb(196, 56, 31), rgb(216, 137, 49), rgb(220, 165, 56)]
    let band: CGFloat = 0.12
    let offset: CGFloat = 0.04   // centre of the four bands, towards the lower right
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    ctx.translateBy(x: tile.midX, y: tile.midY)
    ctx.rotate(by: .pi / 4)
    for (i, color) in colors.enumerated() {
        // y' = (y - x)/√2, so the band nearest the top-left has the largest y'.
        let top = (-offset + 2 * band - CGFloat(i) * band) * t
        color.setFill()
        NSRect(x: -t, y: top - band * t, width: 2 * t, height: band * t + 0.5).fill()
    }
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
