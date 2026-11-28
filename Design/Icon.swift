import AppKit
import Foundation
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
}
for scale in [1,2] {
    for size in [16,32,128,256,512] {
        let pixels = scale * size
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 1024)
        transform.concat()
        let tile = NSBezierPath(roundedRect: NSRect(x: 82, y: 82, width: 860, height: 860), xRadius: 192, yRadius: 192)
        NSGradient(starting: color(0.15,0.46,0.39), ending: color(0.055,0.27,0.25))!.draw(in: tile, angle: -60)
        let page = NSBezierPath()
        page.move(to: NSPoint(x: 223,y: 337))
        page.line(to: NSPoint(x: 223,y: 672))
        page.curve(to: NSPoint(x: 485,y: 603), controlPoint1: NSPoint(x: 307,y: 691), controlPoint2: NSPoint(x: 408,y: 653))
        page.line(to: NSPoint(x: 485,y: 274))
        page.curve(to: NSPoint(x: 223,y: 337), controlPoint1: NSPoint(x: 400,y: 321), controlPoint2: NSPoint(x: 308,y: 350))
        page.close()
        color(0.99,0.96,0.82).setFill(); page.fill()
        for (x, bottom, height) in [(539,351,239),(618,315,341),(697,369,283),(776,410,138)] {
            NSBezierPath(roundedRect: NSRect(x: x, y: bottom, width: 44, height: height), xRadius: 22,yRadius: 22).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
