import AppKit

// Run Scripts/make-icon.sh to rebuild the bundled macOS icon.
@main
enum MakeIcon {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileNoSuchFile) }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
                try draw(pixels: size * scale).write(to: output.appendingPathComponent(name), options: .atomic)
            }
        }
    }

    // One continuous corner repeated four times, with transparent space for the Dock.
    static func tile() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 512, y: 100))
        for corner in 0..<4 {
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                switch corner {
                case 0: CGPoint(x: x, y: y)
                case 1: CGPoint(x: 1024 - y, y: x)
                case 2: CGPoint(x: 1024 - x, y: 1024 - y)
                default: CGPoint(x: y, y: 1024 - x)
                }
            }
            path.addLine(to: point(643, 100))
            path.addCurve(to: point(820, 121), control1: point(746, 100), control2: point(781, 101))
            path.addCurve(to: point(903, 204), control1: point(856, 139), control2: point(885, 168))
            path.addCurve(to: point(924, 381), control1: point(923, 243), control2: point(924, 278))
            path.addLine(to: point(924, 512))
        }
        path.closeSubpath()
        return path
    }

    static func draw(pixels: Int) throws -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let graphite = CGGradient(colorSpace: space,
                                        colorComponents: [0.225, 0.225, 0.225, 1, 0.065, 0.065, 0.065, 1],
                                        locations: [0, 1], count: 2) else { throw CocoaError(.fileWriteUnknown) }

        let scale = CGFloat(pixels) / 1024
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        let background = tile()
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 22 * scale,
                          color: CGColor(gray: 0, alpha: 0.32))
        context.addPath(background)
        context.setFillColor(gray: 0.09, alpha: 1)
        context.fillPath()
        context.restoreGState()

        context.addPath(background)
        context.clip()
        context.drawLinearGradient(graphite, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
        context.addPath(background)
        context.setLineWidth(max(6, 1 / scale))
        context.setStrokeColor(gray: 1, alpha: 0.16)
        context.strokePath()

        // Give the emblem more room at Finder list sizes so its two strokes stay legible.
        let height: CGFloat = pixels <= 32 ? 600 : 538
        context.translateBy(x: 512 - 0.48 * height, y: 524 - height / 2)
        context.addPath(VeilGlyph.path(height: height))
        context.setFillColor(gray: 0.98, alpha: 1)
        context.fillPath()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
