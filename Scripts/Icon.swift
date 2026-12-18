import AppKit

let path = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
func color(_ hex: Int) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255,
        alpha: 1)
}
func draw(_ n: Int, _ name: String) throws {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let rect = NSRect(x: 90, y: 90, width: 844, height: 844)
    let tile = NSBezierPath(roundedRect: rect, xRadius: 198, yRadius: 198)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -16), blur: 28, color: color(0x0A4236).withAlphaComponent(0.28).cgColor)
    color(0x0B674F).setFill()
    tile.fill()
    ctx.restoreGState()
    NSGradient(colors: [color(0x05463F), color(0x078069), color(0x50B691)])!.draw(in: tile, angle: 75)
    let book = NSBezierPath()
    book.move(to: NSPoint(x: 216, y: 651))
    book.curve(
        to: NSPoint(x: 484, y: 518), controlPoint1: NSPoint(x: 329, y: 647),
        controlPoint2: NSPoint(x: 428, y: 609))
    book.line(to: NSPoint(x: 484, y: 278))
    book.curve(
        to: NSPoint(x: 216, y: 398), controlPoint1: NSPoint(x: 413, y: 351),
        controlPoint2: NSPoint(x: 318, y: 389))
    book.close()
    NSGradient(starting: color(0x91E5C5), ending: color(0xFCFFF7))!.draw(in: book, angle: 160)
    let leaf = NSBezierPath()
    leaf.move(to: NSPoint(x: 526, y: 282))
    leaf.curve(
        to: NSPoint(x: 801, y: 735), controlPoint1: NSPoint(x: 540, y: 530),
        controlPoint2: NSPoint(x: 423, y: 643))
    leaf.curve(
        to: NSPoint(x: 526, y: 282), controlPoint1: NSPoint(x: 821, y: 405),
        controlPoint2: NSPoint(x: 749, y: 419))
    NSGradient(starting: color(0xBBF2B0), ending: color(0xFFFFFF))!.draw(in: leaf, angle: 85)
    let cut = NSBezierPath()
    cut.move(to: NSPoint(x: 510, y: 244))
    cut.curve(
        to: NSPoint(x: 721, y: 634), controlPoint1: NSPoint(x: 511, y: 425),
        controlPoint2: NSPoint(x: 633, y: 567))
    cut.curve(
        to: NSPoint(x: 543, y: 257), controlPoint1: NSPoint(x: 658, y: 551),
        controlPoint2: NSPoint(x: 586, y: 394))
    cut.close()
    color(0x09745F).setFill()
    cut.fill()
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: path.appendingPathComponent(name + ".png"))
}
for n in [16, 32, 128, 256, 512] {
    try draw(n, "icon_\(n)x\(n)")
    try draw(n * 2, "icon_\(n)x\(n)@2x")
}
