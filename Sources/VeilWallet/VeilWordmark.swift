import SwiftUI
import WalletCore

struct VeilWordmark: View {
    let height: CGFloat

    var body: some View {
        let scale = height / 42.25
        let offset = 8.5 * scale
        ZStack(alignment: .topLeading) {
            Path(VeilGlyph.path(height: height))
            Path { path in
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: x * scale + offset, y: (y - 0.8) * scale)
                }
                path.move(to: point(32, 30))
                path.addCurve(to: point(51, 21), control1: point(40, 30), control2: point(51, 27))
                path.addCurve(to: point(31, 30), control1: point(51, 11), control2: point(33, 15))
                path.addCurve(to: point(49, 36), control1: point(29, 42), control2: point(42, 42))

                path.move(to: point(63, 16))
                path.addLine(to: point(59.5, 32))
                path.addCurve(to: point(65, 38), control1: point(58, 39), control2: point(61, 40))

                path.move(to: point(82, 4))
                path.addLine(to: point(76, 31))
                path.addCurve(to: point(84, 37), control1: point(74, 40), control2: point(79, 41))
            }
            .stroke(style: StrokeStyle(lineWidth: 6.25 * scale, lineCap: .round, lineJoin: .round))
            Circle().frame(width: 7.4 * scale, height: 7.4 * scale)
                .offset(x: 61.9 * scale + offset)
        }
        .frame(width: 89 * scale + offset, height: height)
        .foregroundStyle(Color.veilAccent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("brand.wordmark"))
    }
}
