import AppKit

let args = CommandLine.arguments
guard args.count == 3, let source = NSImage(contentsOfFile: args[1]),
      let rep = source.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) else {
    print("usage: swift scripts/make-icon.swift <artwork.png> <out.png>")
    exit(1)
}

let w = rep.pixelsWide, h = rep.pixelsHigh
source.size = NSSize(width: w, height: h)
func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
var minX = w, minY = h, maxX = 0, maxY = 0
for y in stride(from: 0, to: h, by: 2) {
    for x in stride(from: 0, to: w, by: 2) where alpha(x, y) > 0.5 {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
    }
}
let box = NSRect(x: minX, y: h - maxY, width: maxX - minX, height: maxY - minY)
func sample(_ fx: Double, _ fy: Double) -> NSColor {
    let x = minX + Int(Double(maxX - minX) * fx), y = minY + Int(Double(maxY - minY) * fy)
    return rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.withAlphaComponent(1)
}

let size = 1024.0, art = 824.0, origin = (size - art) / 2
let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)

let rect = NSRect(x: origin, y: origin, width: art, height: art)
let k = 1.28195 * 185.4
let path = NSBezierPath()
path.move(to: NSPoint(x: rect.minX + k, y: rect.maxY))
path.line(to: NSPoint(x: rect.maxX - k, y: rect.maxY))
path.curve(to: NSPoint(x: rect.maxX, y: rect.maxY - k), controlPoint1: NSPoint(x: rect.maxX - k * 0.2, y: rect.maxY), controlPoint2: NSPoint(x: rect.maxX, y: rect.maxY - k * 0.2))
path.line(to: NSPoint(x: rect.maxX, y: rect.minY + k))
path.curve(to: NSPoint(x: rect.maxX - k, y: rect.minY), controlPoint1: NSPoint(x: rect.maxX, y: rect.minY + k * 0.2), controlPoint2: NSPoint(x: rect.maxX - k * 0.2, y: rect.minY))
path.line(to: NSPoint(x: rect.minX + k, y: rect.minY))
path.curve(to: NSPoint(x: rect.minX, y: rect.minY + k), controlPoint1: NSPoint(x: rect.minX + k * 0.2, y: rect.minY), controlPoint2: NSPoint(x: rect.minX, y: rect.minY + k * 0.2))
path.line(to: NSPoint(x: rect.minX, y: rect.maxY - k))
path.curve(to: NSPoint(x: rect.minX + k, y: rect.maxY), controlPoint1: NSPoint(x: rect.minX, y: rect.maxY - k * 0.2), controlPoint2: NSPoint(x: rect.minX + k * 0.2, y: rect.maxY))
path.close()
path.addClip()

NSGradient(starting: sample(0.18, 0.18), ending: sample(0.82, 0.82))!.draw(in: rect, angle: -45)
let bleed = art * 0.04
source.draw(in: rect.insetBy(dx: -bleed, dy: -bleed), from: box, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
