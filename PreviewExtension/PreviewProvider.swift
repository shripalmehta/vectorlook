import Cocoa
import QuickLookUI
import UniformTypeIdentifiers

/// Spacebar preview for .dxf and .cdr files (data-based Quick Look preview, macOS 12+).
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let name = url.lastPathComponent
        let page: (data: Data, size: CGSize)

        if url.pathExtension.lowercased() == "cdr" {
            do {
                page = Renderer.cdrPDF(try CDRReader.read(url: url), fileName: name)
            } catch {
                page = Renderer.messagePDF(title: "Can't read this CorelDRAW file", detail: "\(name)\n\(error)")
            }
        } else {
            do {
                page = Renderer.dxfPDF(try DXFReader.read(url: url), fileName: name)
            } catch {
                page = Renderer.messagePDF(title: "Can't preview this DXF", detail: "\(name)\n\(error)")
            }
        }

        let reply = QLPreviewReply(dataOfContentType: .pdf, contentSize: page.size) { _ in page.data }
        reply.title = name
        return reply
    }
}
