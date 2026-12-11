import XCTest
@testable import VectorLookCore

final class VectorLookCoreTests: XCTestCase {
    func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    }

    func testMixedDXF() throws {
        let d = try DXFReader.read(url: fixture("mixed.dxf"))
        XCTAssertEqual(d.units, .millimeters)
        XCTAssertEqual(d.bounds.minX, 0, accuracy: 1e-6)
        XCTAssertEqual(d.bounds.minY, -15, accuracy: 1e-6)        // ellipse minor radius
        XCTAssertEqual(d.bounds.maxX, 305, accuracy: 1e-6)        // OCS-mirrored circle
        XCTAssertEqual(d.bounds.maxY, 200 + 10 * 2.0.squareRoot(), accuracy: 1e-3) // rotated, scaled block
        XCTAssertEqual(d.skippedCounts["TEXT"], 1)
        XCTAssertNil(d.drawnCounts["TEXT"])
        XCTAssertEqual(d.drawnCounts["LWPOLYLINE"], 2)            // one in model space + one inside the block
        XCTAssertTrue(d.polylines.contains { $0.color == RGB(1, 0, 0) }, "layer colour applied")
    }

    func testCRLFLineEndings() throws {
        let lf = try String(contentsOf: fixture("mixed.dxf"), encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
        let crlf = lf.replacingOccurrences(of: "\n", with: "\r\n")
        let a = try DXFReader.read(data: Data(lf.utf8))
        let b = try DXFReader.read(data: Data(crlf.utf8))
        XCTAssertEqual(a.polylines.count, b.polylines.count)
        XCTAssertEqual(a.drawnCounts, b.drawnCounts)
    }

    func testBulgeIsSemicircleBelowChord() {
        let e = DXFReader.Emitter(doc: .init())
        let pts = e.bulgeArc(Vec2(0, 0), Vec2(20, 0), 1)
        XCTAssertEqual(pts.first!.x, 0, accuracy: 1e-9)
        XCTAssertEqual(pts.last!.x, 20, accuracy: 1e-9)
        XCTAssertEqual(pts.map(\.y).min()!, -10, accuracy: 1e-6)
        for p in pts { XCTAssertEqual((p - Vec2(10, 0)).length, 10, accuracy: 1e-9) }
    }

    func testSplineEndpointsClamped() {
        let ctrl = [Vec2(0, 0), Vec2(1, 2), Vec2(3, 2), Vec2(4, 0)]
        let pts = Spline.evaluate(degree: 3, control: ctrl, knots: [0, 0, 0, 0, 1, 1, 1, 1], weights: [])
        XCTAssertEqual(pts.first!, Vec2(0, 0))
        XCTAssertEqual(pts.last!.x, 4, accuracy: 1e-9)
        XCTAssertEqual(pts[pts.count / 2].y, 1.5, accuracy: 1e-9) // Bezier midpoint
    }

    func testCDRX4Zip() throws {
        let info = try CDRReader.read(url: fixture("x4_sample.cdr"))
        XCTAssertEqual(info.container, .zip)
        XCTAssertEqual(info.version, "X4 (v14)")
        XCTAssertEqual(info.previewFormat, .bmp)
        XCTAssertEqual(info.previewImage, try Data(contentsOf: fixture("thumb_expected.bmp")))
    }

    func testCDRX3Riff() throws {
        let info = try CDRReader.read(url: fixture("x3_sample.cdr"))
        XCTAssertEqual(info.container, .riff)
        XCTAssertEqual(info.version, "X3 (v13)")
        XCTAssertEqual(info.previewImage, try Data(contentsOf: fixture("thumb_expected.bmp")))
    }

    func testNotACDR() {
        XCTAssertThrowsError(try CDRReader.read(data: Data("hello".utf8)))
    }
}
