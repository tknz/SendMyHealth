import AppKit

let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 3,
  hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4096, bitsPerPixel: 32)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
let colors = [
  CGColor(red: 0.015, green: 0.09, blue: 0.16, alpha: 1),
  CGColor(red: 0.02, green: 0.28, blue: 0.34, alpha: 1),
]
context.drawLinearGradient(
  CGGradient(
    colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil)!,
  start: .zero, end: CGPoint(x: 860, y: 1024), options: [.drawsAfterEndLocation])
context.setLineWidth(76)
context.setLineCap(.round)
context.setLineJoin(.round)
context.setStrokeColor(CGColor(red: 0.48, green: 0.98, blue: 0.82, alpha: 1))
func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 150 + x * 724, y: 874 - y * 724) }
context.move(to: point(0.03, 0.63))
for (x, y) in [(0.23, 0.63), (0.37, 0.32), (0.51, 0.78), (0.91, 0.18), (0.61, 0.24)] {
  context.addLine(to: point(x, y))
}
context.move(to: point(0.91, 0.18))
context.addLine(to: point(0.97, 0.48))
context.strokePath()
try bitmap.representation(using: .png, properties: [:])!.write(
  to: URL(fileURLWithPath: "App/Assets.xcassets/AppIcon.appiconset/Send.png"))
