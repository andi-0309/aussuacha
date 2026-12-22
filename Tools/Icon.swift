import AppKit

let dest = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
let rgb = CGColorSpaceCreateDeviceRGB()
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: 1)
}
for n in [16, 32, 128, 256, 512] {
    for zoom in 1...2 {
        let size = n * zoom
        let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let scale = CGFloat(size) / 1024
        ctx.scaleBy(x: scale, y: scale)
        let square = CGPath(
            roundedRect: CGRect(x: 94, y: 94, width: 836, height: 836), cornerWidth: 179, cornerHeight: 179,
            transform: nil)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -13 * scale), blur: 28 * scale, color: CGColor(gray: 0, alpha: 0.36))
        ctx.addPath(square)
        ctx.fillPath()
        ctx.restoreGState()
        func gradient(_ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
            let g = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
            ctx.drawLinearGradient(
                g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.addPath(square)
        ctx.clip()
        gradient(
            [color(0.23, 0.24, 0.26), color(0.09, 0.093, 0.10), color(0.03, 0.035, 0.045)],
            CGPoint(x: 266, y: 930), CGPoint(x: 680, y: 80))
        ctx.addPath(square)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.21))
        ctx.setLineWidth(8)
        ctx.strokePath()
        ctx.translateBy(x: 512, y: 512)
        for _ in 0..<6 {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: 222)
            ctx.rotate(by: -CGFloat.pi / 4)
            let shape = CGPath(
                roundedRect: CGRect(x: -57, y: -172, width: 114, height: 344), cornerWidth: 57, cornerHeight: 57,
                transform: nil)
            ctx.addPath(shape)
            ctx.clip()
            gradient(
                [color(0.60, 0.86, 1), color(0.18, 0.64, 1), color(0.03, 0.39, 0.90)],
                CGPoint(x: 0, y: 172), CGPoint(x: 0, y: -172))
            ctx.restoreGState()
            ctx.rotate(by: CGFloat.pi / 3)
        }
        let bytes = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
        try bytes.write(to: dest.appending(path: "icon_\(n)x\(n)\(zoom == 2 ? "@2x" : "").png"))
    }
}
