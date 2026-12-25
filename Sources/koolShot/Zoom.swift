import CoreGraphics

/// Zooming in on part of a recording: for as long as a zoom mark shows, the video moves in on its box and back out again.
enum ZoomMove {
    /// Seconds to move in, and to move out.
    static let ease = 0.5
    /// How far in, from 0 (not at all) to 1 (all the way), at a moment of a zoom that shows over `span`.
    static func amount(_ span: ClosedRange<Double>, at t: Double) -> Double {
        guard span.contains(t) else { return 0 }
        let e = min(ease, (span.upperBound - span.lowerBound) / 2)
        guard e > 0 else { return 1 }
        let x = min(1, min(t - span.lowerBound, span.upperBound - t) / e)
        return x * x * (3 - 2 * x) // starts and stops gently
    }
    /// The box made the same shape as the page, never smaller than an eighth of it, and kept inside it.
    static func fitted(_ box: CGRect, to page: CGRect) -> CGRect {
        guard page.width > 0, page.height > 0 else { return page }
        let shape = page.width / page.height, b = box.standardized
        var w = max(b.width, b.height * shape, page.width / 8)
        w = min(w, page.width)
        let h = w / shape
        let x = min(max(b.midX - w / 2, page.minX), page.maxX - w), y = min(max(b.midY - h / 2, page.minY), page.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
    /// The part of the page in view at a moment, or nil when the whole page is.
    static func view(_ marks: [Annotation], page: CGRect, at t: Double) -> CGRect? {
        var best: (CGRect, Double)?
        for m in marks where m.tool == .zoom && !m.hidden && m.points.count >= 2 {
            let a = m.span.map { amount($0, at: t) } ?? 1
            if a > (best?.1 ?? 0) { best = (CGRect(x: min(m.points[0].x, m.points[1].x), y: min(m.points[0].y, m.points[1].y), width: abs(m.points[1].x - m.points[0].x), height: abs(m.points[1].y - m.points[0].y)), a) }
        }
        guard let (box, a) = best, a > 0 else { return nil }
        let to = fitted(box, to: page), k = CGFloat(a)
        return CGRect(x: page.minX + (to.minX - page.minX) * k, y: page.minY + (to.minY - page.minY) * k,
                      width: page.width + (to.width - page.width) * k, height: page.height + (to.height - page.height) * k)
    }
}
