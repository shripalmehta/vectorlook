import Foundation

/// A 2D point / vector in drawing units.
public struct Vec2: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public var length: Double { (x * x + y * y).squareRoot() }
}

/// A 3D vector, used for DXF object coordinate systems (OCS).
public struct Vec3: Equatable, Sendable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public func cross(_ o: Vec3) -> Vec3 {
        Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }
    public var normalized: Vec3 {
        let l = (x * x + y * y + z * z).squareRoot()
        return l > 0 ? Vec3(x / l, y / l, z / l) : Vec3(0, 0, 1)
    }
}

/// An sRGB colour, 0...1 per channel.
public struct RGB: Equatable, Hashable, Sendable {
    public var r: Double, g: Double, b: Double
    public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    public static let foreground = RGB(0, 0, 0)

    public var hex: String {
        func c(_ v: Double) -> String { String(format: "%02x", Int((max(0, min(1, v)) * 255).rounded())) }
        return "#" + c(r) + c(g) + c(b)
    }
}

/// One stroked path. Everything a DXF contains is flattened into these.
public struct Polyline: Sendable {
    public var points: [Vec2]
    public var closed: Bool
    public var color: RGB
    public init(points: [Vec2], closed: Bool, color: RGB) {
        self.points = points; self.closed = closed; self.color = color
    }
}

public struct Bounds: Sendable, Equatable {
    public var minX = Double.infinity, minY = Double.infinity
    public var maxX = -Double.infinity, maxY = -Double.infinity
    public init() {}
    public var isEmpty: Bool { !(minX <= maxX && minY <= maxY) }
    public var width: Double { isEmpty ? 0 : maxX - minX }
    public var height: Double { isEmpty ? 0 : maxY - minY }
    public mutating func add(_ p: Vec2) {
        guard p.x.isFinite, p.y.isFinite else { return }
        minX = min(minX, p.x); maxX = max(maxX, p.x)
        minY = min(minY, p.y); maxY = max(maxY, p.y)
    }
}

/// 2D affine transform: p' = (a*x + c*y + tx, b*x + d*y + ty)
public struct Affine2: Sendable {
    public var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0
    public init() {}
    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }
    public static let identity = Affine2()
    public func apply(_ p: Vec2) -> Vec2 { Vec2(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty) }
    /// self ∘ other  (apply `other` first, then `self`)
    public func concat(_ o: Affine2) -> Affine2 {
        Affine2(a: a * o.a + c * o.b, b: b * o.a + d * o.b,
                c: a * o.c + c * o.d, d: b * o.c + d * o.d,
                tx: a * o.tx + c * o.ty + tx, ty: b * o.tx + d * o.ty + ty)
    }
    public static func translate(_ x: Double, _ y: Double) -> Affine2 { Affine2(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y) }
    public static func scale(_ sx: Double, _ sy: Double) -> Affine2 { Affine2(a: sx, b: 0, c: 0, d: sy, tx: 0, ty: 0) }
    public static func rotate(_ rad: Double) -> Affine2 {
        Affine2(a: cos(rad), b: sin(rad), c: -sin(rad), d: cos(rad), tx: 0, ty: 0)
    }
    /// True when the transform mirrors (negative determinant).
    public var mirrors: Bool { a * d - b * c < 0 }
}

/// DXF "arbitrary axis algorithm": maps OCS coordinates to WCS (we keep x, y).
public struct OCS: Sendable {
    let ax: Vec3, ay: Vec3, n: Vec3
    public let isWorld: Bool
    public init(normal: Vec3) {
        let n = normal.normalized
        self.n = n
        isWorld = abs(n.x) < 1e-12 && abs(n.y) < 1e-12 && n.z > 0
        let wy = Vec3(0, 1, 0), wz = Vec3(0, 0, 1)
        let ax = (abs(n.x) < 1.0 / 64 && abs(n.y) < 1.0 / 64) ? wy.cross(n).normalized : wz.cross(n).normalized
        self.ax = ax
        self.ay = n.cross(ax).normalized
    }
    public func toWCS(_ x: Double, _ y: Double, _ z: Double = 0) -> Vec2 {
        if isWorld { return Vec2(x, y) }
        let p = ax * x + ay * y + n * z
        return Vec2(p.x, p.y)
    }
}
