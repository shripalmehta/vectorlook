import AppKit
import CoreGraphics
import ImageIO

/// Draws parsed DXF / CDR data with CoreGraphics. Used by both extensions.
enum Renderer {
    static let background = CGColor(gray: 1, alpha: 1)
    static let captionHeight: CGFloat = 26

    // MARK: DXF

    /// Stroke every polyline, fitted (aspect-preserving, centred) into `rect`. DXF is y-up like CoreGraphics.
    static func draw(_ d: DXFDrawing, in ctx: CGContext, rect: CGRect, lineWidth: CGFloat) {
        let b = d.bounds
        let w = max(b.width, 1e-9), h = max(b.height, 1e-9)
        let scale = min(rect.width / CGFloat(w), rect.height / CGFloat(h))
        let ox = rect.midX - CGFloat(w) * scale / 2
        let oy = rect.midY - CGFloat(h) * scale / 2
        func map(_ p: Vec2) -> CGPoint {
            CGPoint(x: ox + CGFloat(p.x - b.minX) * scale, y: oy + CGFloat(p.y - b.minY) * scale)
        }
        ctx.saveGState()
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        // Batch paths by colour: far fewer state changes for big files.
        var byColor: [RGB: CGMutablePath] = [:]
        for pl in d.polylines {
            let path = byColor[pl.color] ?? CGMutablePath()
            path.addLines(between: pl.points.map(map))
            if pl.closed { path.closeSubpath() }
            byColor[pl.color] = path
        }
        for (color, path) in byColor {
            ctx.setStrokeColor(CGColor(red: color.r, green: color.g, blue: color.b, alpha: 1))
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// A one-page vector PDF: zooming in Quick Look stays sharp.
    static func dxfPDF(_ d: DXFDrawing, fileName: String) -> (Data, CGSize) {
        let longest: CGFloat = 900, margin: CGFloat = 28
        let aspect = CGFloat(max(d.bounds.width, 1e-9) / max(d.bounds.height, 1e-9))
        var art = aspect >= 1 ? CGSize(width: longest, height: longest / aspect)
                              : CGSize(width: longest * aspect, height: longest)
        art.width = max(art.width, 200); art.height = max(art.height, 120)
        let page = CGSize(width: art.width + 2 * margin, height: art.height + 2 * margin + captionHeight)
        let parts = [fileName, d.sizeDescription,
                     "\(d.polylines.count) path\(d.polylines.count == 1 ? "" : "s")",
                     d.skippedCounts.isEmpty ? nil : "not shown: " + d.skippedCounts.keys.sorted().joined(separator: ", ")]
        let caption = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let data = pdf(size: page) { ctx in
            draw(d, in: ctx, rect: CGRect(x: margin, y: margin + captionHeight, width: art.width, height: art.height),
                 lineWidth: 0.5)
            drawCaption(caption, in: ctx, width: page.width, y: margin * 0.6)
        }
        return (data, page)
    }

    // MARK: CDR

    static func cgImage(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func cdrPDF(_ info: CDRInfo, fileName: String) -> (Data, CGSize) {
        let margin: CGFloat = 28
        let version = info.version.map { "CorelDRAW \($0)" } ?? "CorelDRAW"
        guard let data = info.previewImage, let img = cgImage(from: data) else {
            return messagePDF(title: "No embedded preview",
                              detail: "\(fileName)  ·  \(version)\nThis file was saved without a thumbnail, so there is nothing Quick Look can show.")
        }
        // Embedded thumbnails are small; scale them up to a comfortable size.
        let longest: CGFloat = 640
        let iw = CGFloat(img.width), ih = CGFloat(img.height)
        let s = longest / max(iw, ih)
        let art = CGSize(width: iw * s, height: ih * s)
        let page = CGSize(width: max(art.width, 360) + 2 * margin, height: art.height + 2 * margin + captionHeight)
        let caption = "\(fileName)  ·  \(version)  ·  embedded preview \(img.width)×\(img.height) px"
        let pdfData = pdf(size: page) { ctx in
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: (page.width - art.width) / 2, y: margin + captionHeight,
                                     width: art.width, height: art.height))
            drawCaption(caption, in: ctx, width: page.width, y: margin * 0.6)
        }
        return (pdfData, page)
    }

    // MARK: Helpers

    static func messagePDF(title: String, detail: String) -> (Data, CGSize) {
        let page = CGSize(width: 560, height: 220)
        let data = pdf(size: page) { ctx in
            withNSContext(ctx) {
                let p = NSMutableParagraphStyle(); p.alignment = .center
                (title as NSString).draw(in: CGRect(x: 20, y: 120, width: page.width - 40, height: 40), withAttributes: [
                    .font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.black, .paragraphStyle: p])
                (detail as NSString).draw(in: CGRect(x: 30, y: 30, width: page.width - 60, height: 80), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.darkGray, .paragraphStyle: p])
            }
        }
        return (data, page)
    }

    static func pdf(size: CGSize, draw: (CGContext) -> Void) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(background)
        ctx.fill(box)
        draw(ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    static func drawCaption(_ text: String, in ctx: CGContext, width: CGFloat, y: CGFloat) {
        withNSContext(ctx) {
            let p = NSMutableParagraphStyle()
            p.alignment = .center
            p.lineBreakMode = .byTruncatingMiddle
            (text as NSString).draw(in: CGRect(x: 12, y: y, width: width - 24, height: 16), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.gray, .paragraphStyle: p])
        }
    }

    static func withNSContext(_ ctx: CGContext, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Aspect-fit `content` into `box`.
    static func fit(_ content: CGSize, into box: CGSize) -> CGSize {
        guard content.width > 0, content.height > 0 else { return box }
        let s = min(box.width / content.width, box.height / content.height)
        return CGSize(width: max(1, (content.width * s).rounded()), height: max(1, (content.height * s).rounded()))
    }
}
