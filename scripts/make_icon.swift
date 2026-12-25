import AppKit
import CoreGraphics

// Generates a crisp 1024x1024 macOS app icon PNG for ShuttleDeck
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let size: CGFloat = 1024

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// Outer macOS icon margin (approx 10% inset for Big Sur+ squircle)
let inset: CGFloat = 92
let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = 196

// Clip to rounded squircle
let bgPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
cg.saveGState()
cg.addPath(bgPath)
cg.clip()

// Deep indigo -> ocean teal gradient
let colorSpace = CGColorSpaceCreateDeviceRGB()
let colors: [CGColor] = [
    CGColor(red: 0.16, green: 0.20, blue: 0.62, alpha: 1.0),
    CGColor(red: 0.22, green: 0.34, blue: 0.86, alpha: 1.0),
    CGColor(red: 0.06, green: 0.64, blue: 0.68, alpha: 1.0)
]
let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: [0.0, 0.52, 1.0])!
cg.drawLinearGradient(
    gradient,
    start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
    end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
    options: []
)

// Subtle glowing radial highlight
let glowColors: [CGColor] = [
    CGColor(red: 0.45, green: 0.92, blue: 0.96, alpha: 0.32),
    CGColor(red: 0.45, green: 0.92, blue: 0.96, alpha: 0.0)
]
let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors as CFArray, locations: [0.0, 1.0])!
cg.drawRadialGradient(
    glow,
    startCenter: CGPoint(x: 680, y: 340),
    startRadius: 20,
    endCenter: CGPoint(x: 680, y: 340),
    endRadius: 420,
    options: []
)

// Draw multi-hop tunnel arc & nodes: Mac -> Hop 1 -> Hop 2 -> Target
let p0 = CGPoint(x: 245, y: 345)
let p1 = CGPoint(x: 420, y: 635)
let p2 = CGPoint(x: 615, y: 410)
let p3 = CGPoint(x: 780, y: 675)

// Soft outer glow stroke
cg.setLineCap(.round)
cg.setLineJoin(.round)
cg.setStrokeColor(CGColor(red: 0.55, green: 0.96, blue: 1.0, alpha: 0.35))
cg.setLineWidth(44)
cg.beginPath()
cg.move(to: p0)
cg.addLine(to: p1)
cg.addLine(to: p2)
cg.addLine(to: p3)
cg.strokePath()

// Crisp main white path
cg.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96))
cg.setLineWidth(20)
cg.beginPath()
cg.move(to: p0)
cg.addLine(to: p1)
cg.addLine(to: p2)
cg.addLine(to: p3)
cg.strokePath()

// Draw nodes
func drawNode(at pt: CGPoint, outerRadius: CGFloat, innerColor: CGColor) {
    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
    cg.fillEllipse(in: CGRect(x: pt.x - outerRadius - 12, y: pt.y - outerRadius - 12, width: (outerRadius + 12) * 2, height: (outerRadius + 12) * 2))

    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    cg.fillEllipse(in: CGRect(x: pt.x - outerRadius, y: pt.y - outerRadius, width: outerRadius * 2, height: outerRadius * 2))

    let innerR = outerRadius * 0.52
    cg.setFillColor(innerColor)
    cg.fillEllipse(in: CGRect(x: pt.x - innerR, y: pt.y - innerR, width: innerR * 2, height: innerR * 2))
}

drawNode(at: p0, outerRadius: 48, innerColor: CGColor(red: 0.24, green: 0.34, blue: 0.90, alpha: 1))
drawNode(at: p1, outerRadius: 44, innerColor: CGColor(red: 0.14, green: 0.56, blue: 0.94, alpha: 1))
drawNode(at: p2, outerRadius: 44, innerColor: CGColor(red: 0.08, green: 0.72, blue: 0.74, alpha: 1))
drawNode(at: p3, outerRadius: 54, innerColor: CGColor(red: 0.13, green: 0.80, blue: 0.48, alpha: 1))

// Inner specular rim
cg.restoreGState()
cg.addPath(bgPath)
cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
cg.setLineWidth(6)
cg.strokePath()

NSGraphicsContext.restoreGraphicsState()

let pngData = rep.representation(using: .png, properties: [:])!
try pngData.write(to: URL(fileURLWithPath: outPath))
print("Generated icon at \(outPath)")
