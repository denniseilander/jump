import AppKit

let dir = CommandLine.arguments[1]
let icons: [(String, String, NSColor)] = [
    ("northwind-rental", "N", NSColor(srgbRed: 0.16, green: 0.42, blue: 0.84, alpha: 1)),
    ("fjord-energy", "F", NSColor(srgbRed: 0.05, green: 0.55, blue: 0.47, alpha: 1)),
]
for (name, letter, color) in icons {
    let size = 256.0
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()
    let text = NSAttributedString(string: letter, attributes: [.font: NSFont.systemFont(ofSize: 150, weight: .heavy), .foregroundColor: NSColor.white])
    let bounds = text.size()
    text.draw(at: NSPoint(x: (size - bounds.width) / 2, y: (size - bounds.height) / 2))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
}
