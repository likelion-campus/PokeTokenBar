import Foundation

/// The stage both table games lay out on: 100u wide and 62.5u high (16:10), centred. Percentages are of its width (x) and height (y).
struct PlazaTableStage: Equatable {
    static let aspect: CGFloat = 1.6
    /// One hundredth of the stage's width.
    let unit: CGFloat
    /// The stage's top-left corner in the viewport.
    let origin: CGPoint

    init(viewport: CGSize) {
        self.init(box: CGRect(origin: .zero, size: viewport))
    }

    /// The stage fitted in `box` (the whole window by default; a smaller box for the chat corner candidates), centred in it.
    init(box: CGRect) {
        unit = min(box.width, box.height * Self.aspect) / 100
        let stageH = 100 * unit / Self.aspect
        origin = CGPoint(x: box.minX + (box.width - 100 * unit) / 2, y: box.minY + (box.height - stageH) / 2)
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
}
