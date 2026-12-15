// Draws the Їжак icon: an 80s pixel-art hedgehog in front of a synthwave sunset.
// Usage: swift make_icon.swift <iconset dir> [<docs dir>]
//   writes the .iconset PNGs, and if a docs dir is given: icon.png, favicon.png, sprite.png
import AppKit

// MARK: Sprite (facing right).  K outline, S spikes, s spike highlight, F face, f face shadow,
// E eye, W eye shine, N nose, P cheek, L feet.
let sprite: [String] = [
    "......K...K...K..........",
    ".....KsK.KsK.KsK.........",
    "...KKSSSKSSSKSSSKK.......",
    "..KsSSSSSSsSSSSSSsK......",
    ".KSSSSsSSSSSSsSSSSSK.....",
    "KsSSSSSSSsSSSSSSsSSSK....",
    ".KSSsSSSSSSSsSSSSSSSKKK..",
    "KSSSSSSsSSSSSSSSSSKKFFFK.",
    ".KSSSsSSSSSsSSSSSKFFFFFFK",
    "KSsSSSSSSSSSSsSSKFFFFEWFFK",
    ".KSSSSsSSSSSSSSKFFFFFEEFFFK",
    "KSSSSSSSSsSSSSSKFPPFFFFFFFNK",
    ".KSSsSSSSSSSSSSKfFFFFFFFFKK.",
    "..KKSSSSSSSSSSSKffFFFFFFKK..",
    "...KKKKKKKKKKKKKKKKKKKKKK...",
    "....KLLK........KLLK........",
    "....KKKK........KKKK........",
]

func rgb(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

let palette: [Character: NSColor] = [
    "K": rgb(0x1b0f0a), "S": rgb(0x8a4b22), "s": rgb(0xd98a3d), "F": rgb(0xf6cf8e),
    "f": rgb(0xd9a25e), "E": rgb(0x000000), "W": rgb(0xffffff), "N": rgb(0x000000),
    "P": rgb(0xff7a8a), "L": rgb(0x5a2e14),
]

let N = 32
typealias Grid = [[NSColor?]]

func spriteGrid() -> Grid {
    let w = sprite.map(\.count).max()!
    var g: Grid = Array(repeating: Array(repeating: nil, count: w), count: sprite.count)
    for (y, row) in sprite.enumerated() {
        for (x, ch) in row.enumerated() {
            // Spikes get diagonal strokes pointing up and back
            if ch == "S" || ch == "s" {
                let d = ((x - y) % 4 + 4) % 4
                g[y][x] = d == 0 ? palette["s"] : palette["S"]
            } else {
                g[y][x] = palette[ch]
            }
        }
    }
    return g
}

func iconGrid() -> Grid {
    var g: Grid = Array(repeating: Array(repeating: nil, count: N), count: N)
    let horizon = 20
    // Sky bands, dithered where they meet
    let bands: [(Int, UInt32)] = [(0, 0x120a2a), (6, 0x24114f), (10, 0x431873), (14, 0x7d2183), (17, 0xc8327e)]
    for y in 0..<horizon {
        var c = bands[0].1
        for (start, col) in bands where y >= start { c = col }
        g[y] = Array(repeating: rgb(c), count: N)
        if let next = bands.first(where: { $0.0 == y + 1 }) {
            for x in 0..<N where x % 2 == 0 { g[y][x] = rgb(next.1) }
        }
    }
    // Stars
    for (x, y) in [(3, 2), (9, 4), (27, 1), (28, 4), (14, 1), (30, 7), (5, 8), (25, 9)] { g[y][x] = rgb(0xfff4d6) }
    // Striped sun
    let cx = 16.0, cy = 11.5, r = 8.0
    for y in 0..<horizon {
        if [9, 12, 15].contains(y) { continue }
        for x in 0..<N {
            let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
            if dx * dx + dy * dy <= r * r {
                let t = Double(y - 4) / 12
                g[y][x] = t < 0.35 ? rgb(0xffe14d) : t < 0.7 ? rgb(0xffa53a) : rgb(0xff6a3d)
            }
        }
    }
    // Horizon and neon floor grid
    g[horizon] = Array(repeating: rgb(0xff4fd8), count: N)
    for y in (horizon + 1)..<N {
        g[y] = Array(repeating: rgb(0x1a0b36), count: N)
        let depth = Double(y - horizon)
        for k in -8...8 {
            let x = Int((16 + Double(k) * depth * 1.1).rounded(.down))
            if x >= 0 && x < N { g[y][x] = rgb(0x2fd6ff) }
        }
        if [22, 25, 29].contains(y) { g[y] = Array(repeating: rgb(0x2fd6ff), count: N) }
    }
    // Hedgehog, feet on the floor
    let s = spriteGrid()
    let ox = (N - s[0].count) / 2, oy = 27 - s.count + 1
    for (y, row) in s.enumerated() {
        for (x, c) in row.enumerated() { if let c { g[oy + y][ox + x] = c } }
    }
    return g
}

func render(_ g: Grid, size: Int, rounded: Bool) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.shouldAntialias = false
    let s = CGFloat(size)
    // macOS icon grid: the shape is 824/1024 of the canvas
    let inset = rounded ? s * 100 / 1024 : 0
    let area = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    if rounded {
        ctx.shouldAntialias = true
        NSBezierPath(roundedRect: area, xRadius: area.width * 0.225, yRadius: area.width * 0.225).addClip()
    }
    let rows = g.count, cols = g[0].count
    let cell = area.width / CGFloat(max(rows, cols))
    let x0 = area.minX + (area.width - cell * CGFloat(cols)) / 2
    for (y, row) in g.enumerated() {
        for (x, c) in row.enumerated() {
            guard let c else { continue }
            c.setFill()
            let l = (x0 + CGFloat(x) * cell).rounded(), r = (x0 + CGFloat(x + 1) * cell).rounded()
            let top = (area.maxY - CGFloat(y) * cell).rounded(), bottom = (area.maxY - CGFloat(y + 1) * cell).rounded()
            NSRect(x: l, y: bottom, width: r - l, height: top - bottom).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func write(_ data: Data, _ path: String) { try! data.write(to: URL(fileURLWithPath: path)) }

let args = CommandLine.arguments
let icon = iconGrid()
for base in [16, 32, 128, 256, 512] {
    write(render(icon, size: base, rounded: true), "\(args[1])/icon_\(base)x\(base).png")
    write(render(icon, size: base * 2, rounded: true), "\(args[1])/icon_\(base)x\(base)@2x.png")
}
if args.count > 2 {
    write(render(icon, size: 512, rounded: true), "\(args[2])/icon.png")
    write(render(icon, size: 64, rounded: false), "\(args[2])/favicon.png")
    let s = spriteGrid()
    // Square canvas, one image pixel per sprite pixel; the page scales it up with image-rendering: pixelated
    let side = max(s.count, s[0].count)
    var sq: Grid = Array(repeating: Array(repeating: nil, count: side), count: side)
    for (y, row) in s.enumerated() { for (x, c) in row.enumerated() { sq[side - s.count + y][x] = c } }
    write(render(sq, size: side, rounded: false), "\(args[2])/sprite.png")
}
