// Generates the 1024x1024 FlClash-for-HarmonyOS app icon (the v0.9.7 mark:
// three slanted coral capsules on a transparent field) as PNG.
//
// Usage: swift tools/gen_app_icon.swift <out.png>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "app_icon.png"

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
  fatalError("cannot create context")
}

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  let r = CGFloat((hex >> 16) & 0xFF) / 255
  let g = CGFloat((hex >> 8) & 0xFF) / 255
  let b = CGFloat(hex & 0xFF) / 255
  return CGColor(colorSpace: colorSpace, components: [r, g, b, a])!
}

let coral = rgb(0xF44847)
let coralLight = rgb(0xFF6A5C)
let peach = rgb(0xFFC193)

let start = rgb(0xF44847)
let end = rgb(0xFFBE8F)
let gradient = CGGradient(colorsSpace: colorSpace, colors: [start, coralLight, peach, end] as CFArray, locations: [0, 0.35, 0.7, 1])!

// Flip to top-left origin for easier layout math.
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

func drawCapsule(center: CGPoint, length: CGFloat, thickness: CGFloat, angleDegrees: CGFloat) {
  ctx.saveGState()
  ctx.translateBy(x: center.x, y: center.y)
  ctx.rotate(by: angleDegrees * .pi / 180)
  let rect = CGRect(x: -length / 2, y: -thickness / 2, width: length, height: thickness)
  let path = CGPath(roundedRect: rect, cornerWidth: thickness / 2, cornerHeight: thickness / 2, transform: nil)
  ctx.addPath(path)
  ctx.clip()
  // Gradient runs from the lower-left end to the upper-right end of the bar.
  ctx.drawLinearGradient(
    gradient,
    start: CGPoint(x: -length / 2, y: thickness / 2),
    end: CGPoint(x: length / 2, y: -thickness / 2),
    options: []
  )
  ctx.restoreGState()
}

let angle: CGFloat = -34

// Top bar (long)
drawCapsule(center: CGPoint(x: 492, y: 262), length: 742, thickness: 196, angleDegrees: angle)
// Middle bar (shorter)
drawCapsule(center: CGPoint(x: 520, y: 556), length: 520, thickness: 190, angleDegrees: angle)
// Dot
ctx.saveGState()
let dotCenter = CGPoint(x: 520, y: 878)
let dotRect = CGRect(x: dotCenter.x - 104, y: dotCenter.y - 104, width: 208, height: 208)
let dotPath = CGPath(ellipseIn: dotRect, transform: nil)
ctx.addPath(dotPath)
ctx.clip()
ctx.drawLinearGradient(
  gradient,
  start: CGPoint(x: dotCenter.x - 104, y: dotCenter.y + 104),
  end: CGPoint(x: dotCenter.x + 104, y: dotCenter.y - 104),
  options: []
)
ctx.restoreGState()

guard let image = ctx.makeImage() else { fatalError("no image") }
let url = URL(fileURLWithPath: outPath) as CFURL
guard let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) else {
  fatalError("cannot create png destination")
}
CGImageDestinationAddImage(dest, image, nil)
if !CGImageDestinationFinalize(dest) {
  fatalError("cannot write png")
}
print("wrote \(outPath)")
