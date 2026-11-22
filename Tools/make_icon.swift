import AppKit
let out = CommandLine.arguments[1]
func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let r = NSRect(x: inset, y: inset, width: s - 2*inset, height: s - 2*inset)
    let bg = NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)
    NSGradient(colors: [NSColor(red: 0.07, green: 0.08, blue: 0.16, alpha: 1), NSColor(red: 0.16, green: 0.10, blue: 0.30, alpha: 1)])!.draw(in: bg, angle: -90)
    // three glowing tiles
    let glow = NSGradient(colors: [NSColor(red: 0.35, green: 0.85, blue: 1, alpha: 1), NSColor(red: 0.62, green: 0.45, blue: 1, alpha: 1), NSColor(red: 1, green: 0.45, blue: 0.8, alpha: 1)])!
    let tw = r.width * 0.22, gap = r.width * 0.06
    let total = tw * 3 + gap * 2
    for i in 0..<3 {
        let x = r.midX - total/2 + CGFloat(i) * (tw + gap)
        let t = NSRect(x: x, y: r.midY - tw/2, width: tw, height: tw)
        let p = NSBezierPath(roundedRect: t, xRadius: tw*0.28, yRadius: tw*0.28)
        if i == 1 {
            glow.draw(in: p, angle: -45)
        } else {
            NSColor(white: 1, alpha: 0.18).setFill(); p.fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base).png"))
    try! render(base*2).write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)@2x.png"))
}
