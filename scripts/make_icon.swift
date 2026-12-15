// アプリアイコン（Resources/AppIcon.icns）を作る。 ./scripts/make_icon.sh から実行する。
// デザイン: 角丸の背景に、FMI のゲージ（円弧）と中心の点。
import AppKit
import CoreGraphics

let size = 1024.0
let output = CommandLine.arguments[1]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError("context") }

func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
let brand = color(0.33, 0.38, 0.93)
let teal = color(0.20, 0.72, 0.78)

// macOS のアイコン枠（824pt の角丸、上下左右に余白）。
let inset = 100.0
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let background = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: color(0, 0, 0, 0.3))
ctx.addPath(background)
ctx.setFillColor(color(0.09, 0.10, 0.20))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(background)
ctx.clip()
let bg = CGGradient(colorsSpace: space, colors: [color(0.13, 0.14, 0.30), color(0.06, 0.07, 0.15)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
ctx.restoreGState()

let center = CGPoint(x: size / 2, y: size / 2)
let radius = 270.0
let line = 74.0
// 薄いトラック
ctx.setLineWidth(line)
ctx.setLineCap(.round)
ctx.setStrokeColor(color(1, 1, 1, 0.10))
ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()

// グラデーションの円弧（約 75%）
let start = CGFloat.pi / 2
let end = start - .pi * 2 * 0.75
ctx.saveGState()
let arc = CGMutablePath()
arc.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
let stroked = arc.copy(strokingWithWidth: line, lineCap: .round, lineJoin: .round, miterLimit: 10)
ctx.addPath(stroked)
ctx.clip()
let arcGradient = CGGradient(colorsSpace: space, colors: [teal, brand] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(arcGradient, start: CGPoint(x: center.x + radius, y: center.y - radius), end: CGPoint(x: center.x - radius, y: center.y + radius), options: [])
ctx.restoreGState()

// 中心の照準
ctx.setFillColor(color(1, 1, 1, 0.95))
ctx.fillEllipse(in: CGRect(x: center.x - 58, y: center.y - 58, width: 116, height: 116))
ctx.setStrokeColor(color(1, 1, 1, 0.35))
ctx.setLineWidth(18)
for angle in stride(from: 0.0, to: .pi * 2, by: .pi / 2) {
    ctx.move(to: CGPoint(x: center.x + cos(angle) * 110, y: center.y + sin(angle) * 110))
    ctx.addLine(to: CGPoint(x: center.x + cos(angle) * 160, y: center.y + sin(angle) * 160))
}
ctx.strokePath()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
