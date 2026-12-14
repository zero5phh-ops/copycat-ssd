import SwiftUI

/// The CopyCat SSD mark: a cat, and its copy behind it.
/// Pure SwiftUI shapes, drawn in a 1024×1024 design space, so the same code
/// makes the in-app logo and (via tools/render_icon.swift) the App Store icon.
struct LogoMark: View {
    var size: CGFloat = 120
    var background = true

    static let orangeTop = Color(red: 1.00, green: 0.72, blue: 0.30)
    static let orangeBottom = Color(red: 1.00, green: 0.42, blue: 0.24)
    static let ink = Color(red: 0.23, green: 0.15, blue: 0.10)
    static let nose = Color(red: 1.00, green: 0.48, blue: 0.54)

    var body: some View {
        ZStack {
            if background {
                LinearGradient(colors: [Self.orangeTop, Self.orangeBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            // The copy: same cat, behind, tilted.
            CatHead()
                .fill(Color.white.opacity(0.42))
                .rotationEffect(.degrees(-11), anchor: UnitPoint(x: 0.5, y: 0.6))
                .offset(x: -92, y: -40)
            // The cat.
            CatHead()
                .fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 24, x: 0, y: 14)
                .offset(x: 40, y: 30)
            CatFace()
                .offset(x: 40, y: 30)
        }
        .frame(width: 1024, height: 1024)
        .scaleEffect(size / 1024)
        .frame(width: size, height: size)
        .clipped()
    }
}

/// Head = a soft rounded card with two ears.
struct CatHead: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 1024
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var head = Path()
        head.addRoundedRect(in: CGRect(origin: p(282, 330), size: CGSize(width: 460 * s, height: 500 * s)),
                            cornerSize: CGSize(width: 120 * s, height: 120 * s), style: .continuous)
        var left = Path()
        left.move(to: p(292, 480))
        left.addLine(to: p(316, 236))
        left.addQuadCurve(to: p(374, 214), control: p(328, 190))
        left.addLine(to: p(478, 336))
        left.closeSubpath()
        var right = Path()
        right.move(to: p(546, 336))
        right.addLine(to: p(650, 214))
        right.addQuadCurve(to: p(708, 236), control: p(696, 190))
        right.addLine(to: p(732, 480))
        right.closeSubpath()
        // Union, so overlapping parts never cancel out.
        return Path(head.cgPath.union(left.cgPath).union(right.cgPath))
    }
}

struct CatFace: View {
    var body: some View {
        ZStack {
            Ellipse().fill(LogoMark.ink).frame(width: 58, height: 82).position(x: 420, y: 560)
            Ellipse().fill(LogoMark.ink).frame(width: 58, height: 82).position(x: 604, y: 560)
            Circle().fill(.white).frame(width: 18, height: 18).position(x: 430, y: 540)
            Circle().fill(.white).frame(width: 18, height: 18).position(x: 614, y: 540)
            Nose().fill(LogoMark.nose).frame(width: 62, height: 44).position(x: 512, y: 640)
            Whiskers()
                .stroke(LogoMark.ink.opacity(0.55), style: StrokeStyle(lineWidth: 11, lineCap: .round))
        }
        .frame(width: 1024, height: 1024)
    }
}

struct Nose: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.12, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - r.width * 0.12, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - r.width * 0.06, y: r.minY + r.height * 0.22), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX + r.width * 0.08, y: r.maxY - r.height * 0.06))
        p.addQuadCurve(to: CGPoint(x: r.midX - r.width * 0.08, y: r.maxY - r.height * 0.06), control: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.06, y: r.minY + r.height * 0.22))
        p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.12, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        return p
    }
}

struct Whiskers: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let lines: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (392, 650, 310, 628), (392, 678, 306, 684),
            (632, 650, 714, 628), (632, 678, 718, 684),
        ]
        for (x1, y1, x2, y2) in lines {
            p.move(to: CGPoint(x: x1, y: y1))
            p.addLine(to: CGPoint(x: x2, y: y2))
        }
        return p
    }
}
