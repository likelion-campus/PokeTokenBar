import CoreGraphics

/// Rectangle checks for the layout tests, edge by edge: swift-corelibs's `CGRect.contains` is `union == self`, which a recomputed width breaks by
/// a rounding bit (every row "left the plate" on the Windows CI while the Mac's exact `contains` passed; defect log #390), and `intersects` of two
/// rectangles that only touch is not the same on every engine.
enum PlazaTestGeometry {
    /// `inner` lies within `outer`, give or take `tolerance`.
    static func inside(_ inner: CGRect, _ outer: CGRect, tolerance: CGFloat = 0.01) -> Bool {
        inner.minX >= outer.minX - tolerance && inner.minY >= outer.minY - tolerance
            && inner.maxX <= outer.maxX + tolerance && inner.maxY <= outer.maxY + tolerance
    }

    /// `a` and `b` share more than `tolerance` of area on both axes (rectangles that only touch do not overlap).
    static func overlaps(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.01) -> Bool {
        a.minX < b.maxX - tolerance && b.minX < a.maxX - tolerance && a.minY < b.maxY - tolerance && b.minY < a.maxY - tolerance
    }
}
