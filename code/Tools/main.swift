// Draws the app icon and writes an .iconset folder: icon <Lintel.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, a])!
}

func render(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Work in a 1024-point, top-left origin canvas.
    c.translateBy(x: 0, y: CGFloat(px)); c.scaleBy(x: CGFloat(px) / 1024, y: -CGFloat(px) / 1024)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    c.addPath(CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)); c.clip()
    let dusk = CGGradient(colorsSpace: rgb, colors: [color(0x14323B), color(0x0A171D)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(dusk, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])

    let mark = CGRect(x: 262, y: 300, width: 500, height: 440)
    // Warm light in the doorway, spilling onto the floor.
    c.saveGState()
    c.move(to: CGPoint(x: 405, y: 455)); c.addLine(to: CGPoint(x: 619, y: 455))
    c.addLine(to: CGPoint(x: 619, y: 740)); c.addLine(to: CGPoint(x: 760, y: 924))
    c.addLine(to: CGPoint(x: 264, y: 924)); c.addLine(to: CGPoint(x: 405, y: 740)); c.closePath(); c.clip()
    let glow = CGGradient(colorsSpace: rgb, colors: [color(0xFFD58A), color(0xF39A4A), color(0xF39A4A, 0)] as CFArray, locations: [0, 0.6, 1])!
    c.drawLinearGradient(glow, start: CGPoint(x: 512, y: 455), end: CGPoint(x: 512, y: 924), options: [])
    c.restoreGState()

    c.setShadow(offset: CGSize(width: 0, height: -CGFloat(px) / 90), blur: CGFloat(px) / 40, color: color(0x000000, 0.45))
    c.addPath(Glyph.path(in: mark)); c.setFillColor(color(0xF3EEE4)); c.fillPath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
