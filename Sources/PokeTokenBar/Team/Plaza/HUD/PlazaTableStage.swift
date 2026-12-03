import Foundation

/// The stage both table games lay out on: 100u wide and 62.5u high (16:10), centred. Percentages are of its width (x) and height (y).
struct PlazaTableStage: Equatable {
    static let aspect: CGFloat = 1.6
    /// One hundredth of the stage's width.
    let unit: CGFloat
    /// The stage's top-left corner in the viewport.
    let origin: CGPoint

    init(viewport: CGSize) {
        unit = min(viewport.width, viewport.height * Self.aspect) / 100
        let stageH = 100 * unit / Self.aspect
        origin = CGPoint(x: (viewport.width - 100 * unit) / 2, y: (viewport.height - stageH) / 2)
    }

    var height: CGFloat { 100 * unit / Self.aspect }

    func x(_ percent: CGFloat) -> CGFloat { origin.x + percent * unit }
    func y(_ percent: CGFloat) -> CGFloat { origin.y + percent * height / 100 }

    /// Seat `i` of `n` sits at angle `a = π/2 + 2πi/n` (screen y down: seat 0 at the bottom, then clockwise).
    static func angle(seat i: Int, of n: Int) -> CGFloat { .pi / 2 + 2 * .pi * CGFloat(i) / CGFloat(n) }
}

/// Overlap helpers for shapes laid out on the stage.
enum PlazaTableGeometry {
    /// The four corners of a rectangle of `size` turned by `rotation` about `centre`.
    static func corners(centre: CGPoint, size: CGSize, rotation: CGFloat) -> [CGPoint] {
        let c = cos(rotation), s = sin(rotation)
        return [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)].map { (fx, fy) -> CGPoint in
            let px = fx * size.width, py = fy * size.height
            return CGPoint(x: centre.x + px * c - py * s, y: centre.y + px * s + py * c)
        }
    }

    static func corners(of r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    /// Two convex quadrilaterals keep at least `gap` apart on some edge normal (the separating-axis test).
    static func apart(_ a: [CGPoint], _ b: [CGPoint], gap: CGFloat) -> Bool {
        for poly in [a, b] {
            for k in 0..<4 {
                let p = poly[k], q = poly[(k + 1) % 4]
                let nx = p.y - q.y, ny = q.x - p.x
                let length = (nx * nx + ny * ny).squareRoot()
                guard length > 0 else { continue }
                let pa = a.map { ($0.x * nx + $0.y * ny) / length }, pb = b.map { ($0.x * nx + $0.y * ny) / length }
                if pa.max()! + gap <= pb.min()! || pb.max()! + gap <= pa.min()! { return true }
            }
        }
        return false
    }

    /// A box of `size` centred at `centre`, kept in the window, shrunk by `k` away from `middle` (its outer edge stays put).
    static func seatBox(centre: CGPoint, size: CGSize, middle: CGPoint, viewport: CGSize, shrink k: CGFloat, snap: (CGRect) -> CGRect) -> CGRect {
        var full = snap(CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height))
        // A box the stage's edge would cut off stays in the window.
        full.origin.x = min(max(full.minX, 0), viewport.width - full.width)
        full.origin.y = min(max(full.minY, 0), viewport.height - full.height)
        func pick(_ d: CGFloat, _ lo: CGFloat, _ mid: CGFloat, _ hi: CGFloat, _ dead: CGFloat) -> CGFloat { d < -dead ? lo : (d > dead ? hi : mid) }
        let dx = full.midX - middle.x, dy = full.midY - middle.y
        let anchor = CGPoint(x: pick(dx, full.minX, full.midX, full.maxX, full.width * 0.1), y: pick(dy, full.minY, full.midY, full.maxY, full.height * 0.1))
        return snap(CGRect(x: anchor.x + (full.minX - anchor.x) * k, y: anchor.y + (full.minY - anchor.y) * k, width: full.width * k, height: full.height * k))
    }
}
