import Foundation
import VectorLookCore

// vlcheck file.dxf [out.svg]   – parse a DXF, print a summary, optionally write an SVG
// vlcheck file.cdr [out.img]   – extract the embedded CorelDRAW preview
let args = CommandLine.arguments
guard args.count >= 2 else {
    print("usage: vlcheck <file.dxf|file.cdr> [output]")
    exit(2)
}
let url = URL(fileURLWithPath: args[1])
do {
    if url.pathExtension.lowercased() == "cdr" {
        let info = try CDRReader.read(url: url)
        print("container: \(info.container.rawValue)")
        print("version:   \(info.version ?? "?")")
        print("preview:   \(info.previewSource ?? "none") \(info.previewFormat?.rawValue ?? "") \(info.previewImage?.count ?? 0) bytes")
        if args.count >= 3, let img = info.previewImage { try img.write(to: URL(fileURLWithPath: args[2])) }
    } else {
        let start = Date()
        let d = try DXFReader.read(url: url)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        print("\(url.lastPathComponent): \(d.polylines.count) paths, \(d.pointCount) points, \(d.sizeDescription), \(ms) ms")
        print("  drawn:   \(d.drawnCounts.sorted { $0.key < $1.key })")
        if !d.skippedCounts.isEmpty { print("  skipped: \(d.skippedCounts.sorted { $0.key < $1.key })") }
        if args.count >= 3 { try d.svg().write(toFile: args[2], atomically: true, encoding: .utf8) }
    }
} catch {
    print("\(url.lastPathComponent): error: \(error)")
    exit(1)
}
