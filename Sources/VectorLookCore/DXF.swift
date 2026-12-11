import Foundation

/// Drawing units from the DXF header ($INSUNITS).
public enum DXFUnits: Int, Sendable {
    case unitless = 0, inches = 1, feet = 2, millimeters = 4, centimeters = 5, meters = 6

    public var abbreviation: String? {
        switch self {
        case .unitless: return nil
        case .inches: return "in"
        case .feet: return "ft"
        case .millimeters: return "mm"
        case .centimeters: return "cm"
        case .meters: return "m"
        }
    }
}

public enum DXFError: Error, CustomStringConvertible {
    case binaryDXFNotSupported
    case notADXF
    case nothingToDraw

    public var description: String {
        switch self {
        case .binaryDXFNotSupported: return "Binary DXF files are not supported (save as ASCII DXF)."
        case .notADXF: return "This file does not look like a DXF."
        case .nothingToDraw: return "The DXF has no drawable geometry."
        }
    }
}

/// The parsed, flattened result: everything is a list of stroked polylines.
public struct DXFDrawing: Sendable {
    public var polylines: [Polyline] = []
    public var bounds = Bounds()
    public var units: DXFUnits = .unitless
    public var version: String?
    /// Entity types that were drawn, with counts (model space, after block expansion).
    public var drawnCounts: [String: Int] = [:]
    /// Entity types that were skipped (text, hatches, images...), with counts.
    public var skippedCounts: [String: Int] = [:]

    public var pointCount: Int { polylines.reduce(0) { $0 + $1.points.count } }

    /// e.g. "120.5 × 98.2 mm"
    public var sizeDescription: String {
        guard !bounds.isEmpty else { return "" }
        func f(_ v: Double) -> String {
            let s = String(format: "%.2f", v)
            var t = s
            while t.hasSuffix("0") { t.removeLast() }
            if t.hasSuffix(".") { t.removeLast() }
            return t
        }
        let u = units.abbreviation.map { " " + $0 } ?? " units"
        return "\(f(bounds.width)) × \(f(bounds.height))\(u)"
    }
}

/// A small, dependency-free ASCII DXF reader for previews.
///
/// Supported: LINE, LWPOLYLINE (with bulges), POLYLINE/VERTEX (2D and 3D),
/// CIRCLE, ARC, ELLIPSE, SPLINE (NURBS control points or fit points),
/// SOLID/TRACE/3DFACE outlines, INSERT (nested blocks, scale, rotation, arrays,
/// mirroring) and DIMENSION (via its anonymous block). Layers that are off or
/// frozen are hidden. TEXT, MTEXT, HATCH and IMAGE are skipped: this is meant
/// for hairline cut/outline files.
public enum DXFReader {

    public static func read(url: URL) throws -> DXFDrawing {
        try read(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func read(data: Data) throws -> DXFDrawing {
        if data.starts(with: Array("AutoCAD Binary DXF".utf8)) { throw DXFError.binaryDXFNotSupported }
        let tags = tokenize(data)
        guard tags.contains(where: { $0.code == 0 && $0.value == "SECTION" }) else { throw DXFError.notADXF }
        var doc = Document()
        doc.load(tags)
        var drawing = DXFDrawing()
        drawing.units = doc.units
        drawing.version = doc.version
        var ctx = Emitter(doc: doc)
        for e in doc.entities {
            ctx.emit(e, transform: .identity, byBlockColor: .foreground, insertLayer: nil, depth: 0)
        }
        drawing.polylines = ctx.output
        drawing.drawnCounts = ctx.drawn
        drawing.skippedCounts = ctx.skipped
        for pl in drawing.polylines { for p in pl.points { drawing.bounds.add(p) } }
        if drawing.polylines.isEmpty || drawing.bounds.isEmpty { throw DXFError.nothingToDraw }
        return drawing
    }

    // MARK: - Tokenizer

    struct Tag {
        let code: Int
        let value: String
        var double: Double { Double(value) ?? 0 }
        var int: Int { Int(value) ?? Int(Double(value) ?? 0) }
    }

    static func tokenize(_ data: Data) -> [Tag] {
        var lines: [Substring] = []
        // DXF R2007+ is UTF-8; older files use a code page. We only need
        // numbers and ASCII names, so lossy UTF-8 decoding is fine.
        let text = String(decoding: data, as: UTF8.self)
        lines.reserveCapacity(data.count / 6)
        // Swift treats CRLF as one Character that is not equal to "\n", so match it too
        // (CorelDRAW and AutoCAD write CRLF files).
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            lines.append(line)
        }
        var tags: [Tag] = []
        tags.reserveCapacity(lines.count / 2)
        var i = 0
        while i + 1 < lines.count {
            let codeStr = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let code = Int(codeStr) else { i += 1; continue } // resync on junk
            let value = lines[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            if code != 999 { tags.append(Tag(code: code, value: value)) }
            i += 2
        }
        return tags
    }

    // MARK: - Document model

    struct Entity {
        let type: String
        var tags: [Tag]
        var children: [Entity] = []   // VERTEX list for POLYLINE

        func first(_ code: Int) -> Tag? { tags.first { $0.code == code } }
        func double(_ code: Int, _ def: Double = 0) -> Double { first(code)?.double ?? def }
        func int(_ code: Int) -> Int? { first(code)?.int }
        func string(_ code: Int) -> String? { first(code)?.value }
        var layer: String { string(8) ?? "0" }
        var normal: Vec3 {
            Vec3(double(210, 0), double(220, 0), double(230, 1))
        }
    }

    struct Block {
        var base = Vec2(0, 0)
        var entities: [Entity] = []
    }

    struct Layer {
        var color: RGB = .foreground
        var visible = true
    }

    struct Document {
        var units: DXFUnits = .unitless
        var version: String?
        var layers: [String: Layer] = [:]
        var blocks: [String: Block] = [:]
        var entities: [Entity] = []

        mutating func load(_ tags: [Tag]) {
            var i = 0
            while i < tags.count {
                guard tags[i].code == 0, tags[i].value == "SECTION", i + 1 < tags.count else { i += 1; continue }
                let name = tags[i + 1].value
                var j = i + 2
                while j < tags.count, !(tags[j].code == 0 && tags[j].value == "ENDSEC") { j += 1 }
                let body = Array(tags[(i + 2)..<j])
                switch name {
                case "HEADER": loadHeader(body)
                case "TABLES": loadTables(body)
                case "BLOCKS": loadBlocks(body)
                case "ENTITIES": entities = Document.assemble(Document.split(body))
                default: break
                }
                i = j + 1
            }
        }

        mutating func loadHeader(_ tags: [Tag]) {
            for (k, t) in tags.enumerated() where t.code == 9 && k + 1 < tags.count {
                let v = tags[k + 1]
                switch t.value {
                case "$INSUNITS": units = DXFUnits(rawValue: v.int) ?? .unitless
                case "$ACADVER": version = v.value
                default: break
                }
            }
        }

        mutating func loadTables(_ tags: [Tag]) {
            for e in Document.split(tags) where e.type == "LAYER" {
                guard let name = e.string(2) else { continue }
                var layer = Layer()
                let aci = e.int(62) ?? 7
                let flags = e.int(70) ?? 0
                layer.visible = aci >= 0 && (flags & 1) == 0
                if let tc = e.int(420) { layer.color = trueColor(tc) } else { layer.color = aciColor(abs(aci)) }
                layers[name] = layer
            }
        }

        mutating func loadBlocks(_ tags: [Tag]) {
            var current: (String, Block)?
            var pending: [Entity] = []
            for e in Document.split(tags) {
                switch e.type {
                case "BLOCK":
                    var b = Block()
                    b.base = Vec2(e.double(10), e.double(20))
                    current = (e.string(2) ?? "", b)
                    pending = []
                case "ENDBLK":
                    if let (name, block) = current {
                        var b = block
                        b.entities = Document.assemble(pending)
                        blocks[name] = b
                    }
                    current = nil
                    pending = []
                default:
                    pending.append(e)
                }
            }
        }

        /// Split a tag stream into entities at each group code 0.
        static func split(_ tags: [Tag]) -> [Entity] {
            var out: [Entity] = []
            var cur: Entity?
            for t in tags {
                if t.code == 0 {
                    if let c = cur { out.append(c) }
                    cur = Entity(type: t.value, tags: [])
                } else {
                    cur?.tags.append(t)
                }
            }
            if let c = cur { out.append(c) }
            return out
        }

        /// Attach VERTEX records to their POLYLINE; drop ATTRIB/SEQEND.
        static func assemble(_ flat: [Entity]) -> [Entity] {
            var out: [Entity] = []
            var poly: Entity?
            for e in flat {
                switch e.type {
                case "POLYLINE":
                    if let p = poly { out.append(p) }
                    poly = e
                case "VERTEX":
                    poly?.children.append(e)
                case "SEQEND":
                    if let p = poly { out.append(p); poly = nil }
                case "ATTRIB":
                    continue
                default:
                    if let p = poly { out.append(p); poly = nil }
                    out.append(e)
                }
            }
            if let p = poly { out.append(p) }
            return out
        }
    }

    // MARK: - Geometry emission

    struct Emitter {
        let doc: Document
        var output: [Polyline] = []
        var drawn: [String: Int] = [:]
        var skipped: [String: Int] = [:]
        var budget = 5_000_000 // max points, protects Quick Look from huge files

        init(doc: Document) { self.doc = doc }

        mutating func add(_ pts: [Vec2], closed: Bool, color: RGB, transform: Affine2) {
            guard pts.count >= 2, budget > 0 else { return }
            budget -= pts.count
            output.append(Polyline(points: pts.map(transform.apply), closed: closed, color: color))
        }

        func resolveColor(_ e: Entity, byBlock: RGB, insertLayer: String?) -> RGB {
            if let tc = e.int(420) { return trueColor(tc) }
            let aci = e.int(62) ?? 256
            if aci == 0 { return byBlock }
            if aci == 256 {
                var layerName = e.layer
                if layerName == "0", let il = insertLayer { layerName = il }
                return doc.layers[layerName]?.color ?? .foreground
            }
            return aciColor(abs(aci))
        }

        func isVisible(_ e: Entity, insertLayer: String?) -> Bool {
            if e.int(67) == 1 { return false }   // paper space
            if e.int(60) == 1 { return false }   // invisible
            var layerName = e.layer
            if layerName == "0", let il = insertLayer { layerName = il }
            return doc.layers[layerName]?.visible ?? true
        }

        mutating func emit(_ e: Entity, transform: Affine2, byBlockColor: RGB, insertLayer: String?, depth: Int) {
            guard isVisible(e, insertLayer: insertLayer) else { return }
            let color = resolveColor(e, byBlock: byBlockColor, insertLayer: insertLayer)
            let ocs = OCS(normal: e.normal)
            var didDraw = true

            switch e.type {
            case "LINE":
                add([Vec2(e.double(10), e.double(20)), Vec2(e.double(11), e.double(21))],
                    closed: false, color: color, transform: transform)

            case "CIRCLE":
                let t = transform.concat(ocs.affine(z: e.double(30)))
                let c = Vec2(e.double(10), e.double(20))
                add(arcPoints(center: c, radius: e.double(40), start: 0, sweep: 2 * .pi, includeEnd: false),
                    closed: true, color: color, transform: t)

            case "ARC":
                let t = transform.concat(ocs.affine(z: e.double(30)))
                let c = Vec2(e.double(10), e.double(20))
                let a0 = e.double(50) * .pi / 180
                var a1 = e.double(51) * .pi / 180
                while a1 <= a0 { a1 += 2 * .pi }
                add(arcPoints(center: c, radius: e.double(40), start: a0, sweep: a1 - a0, includeEnd: true),
                    closed: false, color: color, transform: t)

            case "ELLIPSE":
                add(ellipsePoints(e), closed: isFullEllipse(e), color: color, transform: transform)

            case "LWPOLYLINE":
                var verts: [(Vec2, Double)] = []
                for tag in e.tags {
                    switch tag.code {
                    case 10: verts.append((Vec2(tag.double, 0), 0))
                    case 20: if !verts.isEmpty { verts[verts.count - 1].0.y = tag.double }
                    case 42: if !verts.isEmpty { verts[verts.count - 1].1 = tag.double }
                    default: break
                    }
                }
                let closed = ((e.int(70) ?? 0) & 1) != 0
                let t = transform.concat(ocs.affine(z: e.double(38)))
                add(bulgePolyline(verts, closed: closed), closed: closed, color: color, transform: t)

            case "POLYLINE":
                let flags = e.int(70) ?? 0
                if flags & (16 | 64) != 0 { didDraw = false; skipped["POLYLINE (mesh)", default: 0] += 1; break }
                let closed = (flags & 1) != 0
                let is3D = (flags & 8) != 0
                var verts: [(Vec2, Double)] = []
                for v in e.children {
                    let vf = v.int(70) ?? 0
                    if vf & 16 != 0 { continue } // spline frame control point
                    verts.append((Vec2(v.double(10), v.double(20)), is3D ? 0 : v.double(42)))
                }
                let t = is3D ? transform : transform.concat(ocs.affine(z: e.double(30)))
                add(bulgePolyline(verts, closed: closed), closed: closed, color: color, transform: t)

            case "SPLINE":
                let (pts, closed) = splinePoints(e)
                add(pts, closed: closed, color: color, transform: transform)

            case "SOLID", "TRACE":
                let t = transform.concat(ocs.affine(z: e.double(30)))
                var corners = [Vec2(e.double(10), e.double(20)), Vec2(e.double(11), e.double(21)),
                               Vec2(e.double(13, e.double(12)), e.double(23, e.double(22))),
                               Vec2(e.double(12), e.double(22))]
                if corners[2] == corners[3] { corners.removeLast() }
                add(corners, closed: true, color: color, transform: t)

            case "3DFACE":
                var corners = [Vec2(e.double(10), e.double(20)), Vec2(e.double(11), e.double(21)),
                               Vec2(e.double(12), e.double(22)), Vec2(e.double(13), e.double(23))]
                if corners[2] == corners[3] { corners.removeLast() }
                add(corners, closed: true, color: color, transform: transform)

            case "INSERT":
                didDraw = false
                guard depth < 16, let name = e.string(2), let block = doc.blocks[name] else { break }
                let sx = e.double(41, 1), sy = e.double(42, 1)
                let rot = e.double(50) * .pi / 180
                let cols = max(1, e.int(70) ?? 1), rows = max(1, e.int(71) ?? 1)
                let cs = e.double(44), rs = e.double(45)
                let base = transform
                    .concat(ocs.affine(z: e.double(30)))
                    .concat(.translate(e.double(10), e.double(20)))
                    .concat(.rotate(rot))
                let local = Affine2.scale(sx, sy).concat(.translate(-block.base.x, -block.base.y))
                let layer = (e.layer == "0" ? insertLayer : nil) ?? e.layer
                for r in 0..<min(rows, 1000) {
                    for c in 0..<min(cols, 1000) {
                        let t = base.concat(.translate(Double(c) * cs, Double(r) * rs)).concat(local)
                        for child in block.entities {
                            emit(child, transform: t, byBlockColor: color, insertLayer: layer, depth: depth + 1)
                        }
                    }
                }

            case "DIMENSION":
                didDraw = false
                guard depth < 16, let name = e.string(2), let block = doc.blocks[name] else { break }
                for child in block.entities {
                    emit(child, transform: transform, byBlockColor: color, insertLayer: e.layer, depth: depth + 1)
                }

            case "POINT", "VIEWPORT":
                didDraw = false

            default:
                didDraw = false
                skipped[e.type, default: 0] += 1
            }
            if didDraw { drawn[e.type, default: 0] += 1 }
        }

        // MARK: Shapes

        func arcPoints(center: Vec2, radius r: Double, start: Double, sweep: Double, includeEnd: Bool) -> [Vec2] {
            guard r > 0, sweep.isFinite else { return [] }
            let n = max(8, Int((abs(sweep) / (2 * .pi) * 128).rounded(.up)))
            let count = includeEnd ? n + 1 : n
            return (0..<count).map { i in
                let a = start + sweep * Double(i) / Double(n)
                return Vec2(center.x + r * cos(a), center.y + r * sin(a))
            }
        }

        func bulgePolyline(_ verts: [(Vec2, Double)], closed: Bool) -> [Vec2] {
            guard !verts.isEmpty else { return [] }
            var out: [Vec2] = []
            let segCount = closed ? verts.count : verts.count - 1
            out.append(verts[0].0)
            if segCount <= 0 { return out }
            for i in 0..<segCount {
                let (p1, bulge) = verts[i]
                let p2 = verts[(i + 1) % verts.count].0
                if abs(bulge) > 1e-9 {
                    let arc = bulgeArc(p1, p2, bulge)
                    out.append(contentsOf: arc.dropFirst())
                } else {
                    out.append(p2)
                }
            }
            if closed, out.count > 1, out.last! == out.first! { out.removeLast() }
            return out
        }

        /// Arc from p1 to p2 with DXF bulge (tan of a quarter of the included angle; + = CCW).
        func bulgeArc(_ p1: Vec2, _ p2: Vec2, _ bulge: Double) -> [Vec2] {
            let chord = p2 - p1
            let d = chord.length
            guard d > 1e-12 else { return [p1, p2] }
            let theta = 4 * atan(bulge)               // signed included angle
            let r = d / (2 * sin(theta / 2))           // signed radius
            let mid = (p1 + p2) * 0.5
            let h = r * cos(theta / 2)                 // signed distance mid→center
            let nrm = Vec2(-chord.y / d, chord.x / d)  // left normal
            let c = mid + nrm * h
            let a0 = atan2(p1.y - c.y, p1.x - c.x)
            return arcPoints(center: c, radius: abs(r), start: a0, sweep: theta, includeEnd: true)
        }

        func isFullEllipse(_ e: Entity) -> Bool {
            let s = e.double(41, 0), t = e.double(42, 2 * .pi)
            return abs((t - s) - 2 * .pi) < 1e-6 || abs(t - s) < 1e-9
        }

        func ellipsePoints(_ e: Entity) -> [Vec2] {
            let c = Vec3(e.double(10), e.double(20), e.double(30))
            let major = Vec3(e.double(11), e.double(21), e.double(31))
            let ratio = e.double(40, 1)
            let minor = e.normal.normalized.cross(major) * ratio
            var s = e.double(41, 0), t = e.double(42, 2 * .pi)
            while t <= s { t += 2 * .pi }
            let full = isFullEllipse(e)
            if full { s = 0; t = 2 * .pi }
            let n = max(16, Int(((t - s) / (2 * .pi) * 128).rounded(.up)))
            let count = full ? n : n + 1
            return (0..<count).map { i in
                let a = s + (t - s) * Double(i) / Double(n)
                let p = c + major * cos(a) + minor * sin(a)
                return Vec2(p.x, p.y)
            }
        }

        func splinePoints(_ e: Entity) -> ([Vec2], Bool) {
            let flags = e.int(70) ?? 0
            let closed = (flags & 1) != 0
            let degree = max(1, e.int(71) ?? 3)
            var knots: [Double] = []
            var ctrl: [Vec2] = []
            var weights: [Double] = []
            var fit: [Vec2] = []
            for t in e.tags {
                switch t.code {
                case 40: knots.append(t.double)
                case 41: weights.append(t.double)
                case 10: ctrl.append(Vec2(t.double, 0))
                case 20: if !ctrl.isEmpty { ctrl[ctrl.count - 1].y = t.double }
                case 11: fit.append(Vec2(t.double, 0))
                case 21: if !fit.isEmpty { fit[fit.count - 1].y = t.double }
                default: break
                }
            }
            if ctrl.count >= 2 {
                return (Spline.evaluate(degree: degree, control: ctrl, knots: knots, weights: weights), closed)
            }
            if fit.count >= 2 { return (Spline.catmullRom(fit, closed: closed), closed) }
            return ([], false)
        }
    }
}

extension OCS {
    /// OCS→WCS projection onto the XY plane as a 2D affine transform at elevation z.
    func affine(z: Double) -> Affine2 {
        if isWorld { return Affine2.translate(0, 0) }
        return Affine2(a: ax.x, b: ax.y, c: ay.x, d: ay.y, tx: n.x * z, ty: n.y * z)
    }
}

// MARK: - Splines

public enum Spline {
    /// Evaluate a (rational) B-spline with de Boor's algorithm.
    public static func evaluate(degree p0: Int, control: [Vec2], knots k0: [Double], weights w0: [Double]) -> [Vec2] {
        let n = control.count
        let p = min(p0, n - 1)
        var knots = k0
        if knots.count != n + p + 1 {
            // Missing / inconsistent knots: fall back to a clamped uniform vector.
            knots = clampedUniformKnots(count: n, degree: p)
        }
        let w = (w0.count == n) ? w0 : Array(repeating: 1, count: n)
        let t0 = knots[p], t1 = knots[n]
        guard t1 > t0 else { return control }
        let samples = min(8000, max(64, n * 10))
        var out: [Vec2] = []
        out.reserveCapacity(samples + 1)
        var span = p
        for s in 0...samples {
            let t = t0 + (t1 - t0) * Double(s) / Double(samples)
            while span < n - 1 && t >= knots[span + 1] { span += 1 }
            out.append(deBoor(span: span, t: t, p: p, knots: knots, ctrl: control, w: w))
        }
        return out
    }

    static func deBoor(span k: Int, t: Double, p: Int, knots: [Double], ctrl: [Vec2], w: [Double]) -> Vec2 {
        // homogeneous coordinates (x*w, y*w, w)
        var dx = [Double](repeating: 0, count: p + 1)
        var dy = dx, dw = dx
        for j in 0...p {
            let i = j + k - p
            dx[j] = ctrl[i].x * w[i]; dy[j] = ctrl[i].y * w[i]; dw[j] = w[i]
        }
        if p > 0 {
            for r in 1...p {
                for j in stride(from: p, through: r, by: -1) {
                    let i = j + k - p
                    let denom = knots[i + 1 + p - r] - knots[i]
                    let a = denom == 0 ? 0 : (t - knots[i]) / denom
                    dx[j] = (1 - a) * dx[j - 1] + a * dx[j]
                    dy[j] = (1 - a) * dy[j - 1] + a * dy[j]
                    dw[j] = (1 - a) * dw[j - 1] + a * dw[j]
                }
            }
        }
        let ww = dw[p] == 0 ? 1 : dw[p]
        return Vec2(dx[p] / ww, dy[p] / ww)
    }

    static func clampedUniformKnots(count n: Int, degree p: Int) -> [Double] {
        var k: [Double] = []
        let inner = n - p - 1
        for _ in 0...p { k.append(0) }
        if inner > 0 { for i in 1...inner { k.append(Double(i) / Double(inner + 1)) } }
        for _ in 0...p { k.append(1) }
        return k
    }

    /// Smooth curve through fit points (used when a SPLINE only stores fit points).
    public static func catmullRom(_ pts: [Vec2], closed: Bool, steps: Int = 12) -> [Vec2] {
        let n = pts.count
        guard n >= 3 else { return pts }
        func at(_ i: Int) -> Vec2 {
            if closed { return pts[((i % n) + n) % n] }
            return pts[max(0, min(n - 1, i))]
        }
        var out: [Vec2] = []
        let segs = closed ? n : n - 1
        for i in 0..<segs {
            let p0 = at(i - 1), p1 = at(i), p2 = at(i + 1), p3 = at(i + 2)
            for s in 0..<steps {
                let t = Double(s) / Double(steps), t2 = t * t, t3 = t2 * t
                let x = 0.5 * (2 * p1.x + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3)
                let y = 0.5 * (2 * p1.y + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
                out.append(Vec2(x, y))
            }
        }
        if !closed { out.append(pts[n - 1]) }
        return out
    }
}

// MARK: - Colours

func trueColor(_ v: Int) -> RGB {
    RGB(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
}

/// AutoCAD Color Index → RGB. 7 (white/black) maps to the foreground (black on a light preview).
public func aciColor(_ aci: Int) -> RGB {
    switch aci {
    case 1: return RGB(1, 0, 0)
    case 2: return RGB(0.85, 0.75, 0)      // pure yellow is unreadable on white
    case 3: return RGB(0, 0.75, 0)
    case 4: return RGB(0, 0.7, 0.8)
    case 5: return RGB(0, 0, 1)
    case 6: return RGB(0.85, 0, 0.85)
    case 7, 0, 256, 257: return .foreground
    case 8: return RGB(0.5, 0.5, 0.5)
    case 9: return RGB(0.65, 0.65, 0.65)
    case 250...255:
        let g = [0.2, 0.31, 0.41, 0.51, 0.68, 0.85][aci - 250]
        return RGB(g, g, g)
    case 10...249:
        let hue = Double((aci - 10) / 10) * 15.0 / 360.0
        let v = aci % 10
        let value = [1.0, 1.0, 0.8, 0.8, 0.6, 0.6, 0.5, 0.5, 0.3, 0.3][v]
        let sat = v % 2 == 0 ? 1.0 : 0.5
        return hsv(hue, sat, value)
    default: return .foreground
    }
}

func hsv(_ h: Double, _ s: Double, _ v: Double) -> RGB {
    let i = Int(h * 6) % 6, f = h * 6 - Double(Int(h * 6))
    let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
    switch i {
    case 0: return RGB(v, t, p)
    case 1: return RGB(q, v, p)
    case 2: return RGB(p, v, t)
    case 3: return RGB(p, q, v)
    case 4: return RGB(t, p, v)
    default: return RGB(v, p, q)
    }
}
