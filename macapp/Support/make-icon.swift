// Draws the app icon (a 4x4 pad grid) into an .iconset folder for iconutil.
//   swift Support/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: the tile is ~80% of the canvas.
    let inset = s * 0.1
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let bg = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.22, yRadius: tile.width * 0.22)
    NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.15, blue: 0.22, alpha: 1),
               ending: NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.09, alpha: 1))!.draw(in: bg, angle: -90)
    let pad = tile.insetBy(dx: tile.width * 0.14, dy: tile.width * 0.14)
    let gap = pad.width * 0.06
    let cell = (pad.width - 3 * gap) / 4
    let lit: Set<Int> = [1, 6, 8, 11, 13]
    for row in 0..<4 {
        for col in 0..<4 {
            let r = NSRect(x: pad.minX + CGFloat(col) * (cell + gap), y: pad.minY + CGFloat(row) * (cell + gap),
                           width: cell, height: cell)
            let path = NSBezierPath(roundedRect: r, xRadius: cell * 0.18, yRadius: cell * 0.18)
            if lit.contains(row * 4 + col) {
                NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.2, alpha: 1).setFill()
            } else {
                NSColor(calibratedWhite: 1, alpha: 0.14).setFill()
            }
            path.fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
