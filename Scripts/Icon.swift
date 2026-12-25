import AppKit
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for factor in [2, 3] {
    let side = 60 * factor
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    context.scaleBy(x: CGFloat(factor), y: CGFloat(factor))
    let colours = [NSColor(srgbRed: 0.09, green: 0.52, blue: 1, alpha: 1).cgColor,
                   NSColor(srgbRed: 0.03, green: 0.15, blue: 0.64, alpha: 1).cgColor]
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 60), end: CGPoint(x: 42, y: 0), options: [.drawsAfterEndLocation])
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(5)
    for index in 0...1 {
        context.setStrokeColor(index == 0 ? NSColor.white.cgColor : NSColor(srgbRed: 0.49, green: 1, blue: 0.95, alpha: 1).cgColor)
        context.move(to: CGPoint(x: 21, y: 37))
        context.addLine(to: CGPoint(x: 46, y: 37))
        context.move(to: CGPoint(x: 38, y: 45))
        context.addLine(to: CGPoint(x: 46, y: 37))
        context.addLine(to: CGPoint(x: 38, y: 29))
        context.move(to: CGPoint(x: 13, y: 37))
        context.addLine(to: CGPoint(x: 13.1, y: 37))
        context.strokePath()
        context.translateBy(x: 60, y: 60)
        context.rotate(by: .pi)
    }
    try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("Icon60@\(factor)x.png"))
}
