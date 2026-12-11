import Foundation

public extension DXFDrawing {
    /// Hairline SVG of the drawing (handy for checking the parser without a Mac).
    func svg(maxSize: Double = 800) -> String {
        let b = bounds
        let scale = maxSize / max(b.width, b.height, 1e-9)
        let w = b.width * scale, h = b.height * scale
        var s = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(Int(w + 20))\" height=\"\(Int(h + 20))\">\n"
        s += "<rect width=\"100%\" height=\"100%\" fill=\"white\"/>\n<g fill=\"none\" stroke-width=\"1\">\n"
        for pl in polylines {
            let pts = pl.points.map { p in
                String(format: "%.2f,%.2f", (p.x - b.minX) * scale + 10, (b.maxY - p.y) * scale + 10)
            }.joined(separator: " ")
            s += "<\(pl.closed ? "polygon" : "polyline") stroke=\"\(pl.color.hex)\" points=\"\(pts)\"/>\n"
        }
        return s + "</g>\n</svg>\n"
    }
}
