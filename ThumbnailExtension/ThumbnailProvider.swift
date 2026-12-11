import AppKit
import QuickLookThumbnailing

/// Finder icons / Quick Look thumbnails for .dxf and .cdr files.
final class ThumbnailProvider: QLThumbnailProvider {

    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let url = request.fileURL
        let maxSize = request.maximumSize

        if url.pathExtension.lowercased() == "cdr" {
            do {
                let info = try CDRReader.read(url: url)
                guard let data = info.previewImage, let img = Renderer.cgImage(from: data) else {
                    handler(nil, nil) // no embedded thumbnail: Finder keeps the generic icon
                    return
                }
                let size = Renderer.fit(CGSize(width: img.width, height: img.height), into: maxSize)
                let reply = QLThumbnailReply(contextSize: size) { ctx -> Bool in
                    ctx.interpolationQuality = .high
                    ctx.draw(img, in: CGRect(origin: .zero, size: size))
                    return true
                }
                reply.extensionBadge = "CDR"
                handler(reply, nil)
            } catch {
                handler(nil, error)
            }
            return
        }

        do {
            let drawing = try DXFReader.read(url: url)
            let aspect = CGSize(width: max(drawing.bounds.width, 1e-6), height: max(drawing.bounds.height, 1e-6))
            // Keep thumbnails at least a little wide/tall so thin shapes stay visible.
            var size = Renderer.fit(aspect, into: maxSize)
            size.width = max(size.width, maxSize.width * 0.4)
            size.height = max(size.height, maxSize.height * 0.4)
            let canvas = size
            let longest = max(canvas.width, canvas.height)
            let pad = longest * 0.06
            let lineWidth = max(0.75, min(2, longest / 220))
            let reply = QLThumbnailReply(contextSize: canvas) { ctx -> Bool in
                ctx.setFillColor(Renderer.background)
                ctx.fill(CGRect(origin: .zero, size: canvas))
                Renderer.draw(drawing, in: ctx, rect: CGRect(origin: .zero, size: canvas).insetBy(dx: pad, dy: pad),
                              lineWidth: lineWidth)
                return true
            }
            reply.extensionBadge = "DXF"
            handler(reply, nil)
        } catch {
            handler(nil, error)
        }
    }
}
