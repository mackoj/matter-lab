// Draws the app's icon: a laboratory flask with a light in it.
//
//     scripts/make-icon.sh
import AppKit

let folder = URL(filePath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255,
        alpha: alpha)
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

/// The Mac's icons have their own rounded shape and margin; the phone cuts its own.
func draw(_ size: Int, forMac: Bool) throws {
    let alpha: CGImageAlphaInfo = forMac ? .premultipliedLast : .noneSkipLast
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: alpha.rawValue)!
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    if forMac {
        context.translateBy(x: 100, y: 100)
        context.scaleBy(x: 824 / 1024, y: 824 / 1024)
        context.addPath(
            CGPath(
                roundedRect: CGRect(x: 0, y: 0, width: 1024, height: 1024), cornerWidth: 230, cornerHeight: 230,
                transform: nil))
        context.clip()
    }
    context.drawLinearGradient(
        gradient([color(0x1B1464), color(0x3A3AB8), color(0x1FA2B8)]), start: CGPoint(x: 0, y: 1024),
        end: CGPoint(x: 1024, y: 0), options: [])

    let flask = CGMutablePath()
    flask.move(to: CGPoint(x: 422, y: 800))
    flask.addLine(to: CGPoint(x: 422, y: 590))
    flask.addLine(to: CGPoint(x: 246, y: 300))
    flask.addArc(tangent1End: CGPoint(x: 180, y: 190), tangent2End: CGPoint(x: 320, y: 190), radius: 75)
    flask.addArc(tangent1End: CGPoint(x: 844, y: 190), tangent2End: CGPoint(x: 778, y: 300), radius: 75)
    flask.addLine(to: CGPoint(x: 602, y: 590))
    flask.addLine(to: CGPoint(x: 602, y: 800))
    flask.closeSubpath()

    context.saveGState()
    context.addPath(flask)
    context.clip()
    context.setFillColor(color(0xFFFFFF, 0.12))
    context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
    context.clip(to: CGRect(x: 0, y: 0, width: 1024, height: 450))
    context.drawLinearGradient(
        gradient([color(0xFFE27A), color(0xFF9F2E)]), start: CGPoint(x: 512, y: 450), end: CGPoint(x: 512, y: 180),
        options: [])
    context.restoreGState()

    // The light it gives.
    context.drawRadialGradient(
        gradient([color(0xFFE9A0, 0.55), color(0xFFE9A0, 0)]), startCenter: CGPoint(x: 512, y: 330), startRadius: 0,
        endCenter: CGPoint(x: 512, y: 330), endRadius: 480, options: [])

    context.setStrokeColor(color(0xFFFFFF))
    context.setLineWidth(40)
    context.setLineJoin(.round)
    context.setLineCap(.round)
    context.addPath(flask)
    context.strokePath()
    context.move(to: CGPoint(x: 376, y: 810))
    context.addLine(to: CGPoint(x: 648, y: 810))
    context.strokePath()
    context.setFillColor(color(0xFFFFFF, 0.9))
    for (x, y, radius) in [(430, 300, 34), (570, 350, 24), (520, 540, 26), (488, 660, 18)]
        as [(CGFloat, CGFloat, CGFloat)]
    {
        context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
    }

    let image = NSBitmapImageRep(cgImage: context.makeImage()!)
    let name = forMac ? "mac-\(size).png" : "phone.png"
    try image.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
}

try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try draw(1024, forMac: false)
for size in [16, 32, 64, 128, 256, 512, 1024] { try draw(size, forMac: true) }

var images: [[String: String]] = [
    ["filename": "phone.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]
]
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        images.append([
            "filename": "mac-\(points * scale).png", "idiom": "mac", "scale": "\(scale)x",
            "size": "\(points)x\(points)",
        ])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: folder.appending(path: "Contents.json"))
