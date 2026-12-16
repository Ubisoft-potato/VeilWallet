import CoreGraphics

/// The rising arm of the V and the fold above it form the whole emblem.
/// Shared with the macOS icon renderer. Coordinates start at the top left.
enum VeilGlyph {
    static func path(height: CGFloat) -> CGPath {
        let unit = height / 100
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
        let path = CGMutablePath()
        path.move(to: p(1, 27))
        path.addCurve(to: p(15, 16), control1: p(2, 21), control2: p(7, 16))
        path.addCurve(to: p(32, 43), control1: p(27, 16), control2: p(30, 30))
        path.addLine(to: p(39, 76))
        path.addCurve(to: p(76, 10), control1: p(54, 61), control2: p(70, 31))
        path.addCurve(to: p(91, 0), control1: p(78, 4), control2: p(83, 0))
        path.addCurve(to: p(96, 11), control1: p(96, 0), control2: p(98, 3))
        path.addCurve(to: p(45, 96), control1: p(90, 41), control2: p(67, 76))
        path.addCurve(to: p(26, 95), control1: p(40, 101), control2: p(31, 102))
        path.addCurve(to: p(11, 45), control1: p(18, 84), control2: p(15, 57))
        path.addCurve(to: p(1, 27), control1: p(8, 36), control2: p(-1, 35))
        path.closeSubpath()

        path.move(to: p(5, 9))
        path.addCurve(to: p(65, 10), control1: p(26, 2), control2: p(41, -6))
        path.addCurve(to: p(51, 25), control1: p(61, 20), control2: p(56, 24))
        path.addCurve(to: p(5, 9), control1: p(38, 29), control2: p(30, 4))
        path.closeSubpath()
        return path
    }
}
