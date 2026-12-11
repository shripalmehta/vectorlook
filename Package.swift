// swift-tools-version:5.7
// Platform-independent core (DXF/CDR parsing) + a CLI checker + tests.
// The Quick Look extensions themselves are built from project.yml (XcodeGen).
import PackageDescription

let package = Package(
    name: "VectorLook",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "VectorLookCore", targets: ["VectorLookCore"]),
        .executable(name: "vlcheck", targets: ["vlcheck"]),
    ],
    targets: [
        .target(name: "VectorLookCore"),
        .executableTarget(name: "vlcheck", dependencies: ["VectorLookCore"]),
        .testTarget(name: "VectorLookCoreTests", dependencies: ["VectorLookCore"], resources: [.copy("Fixtures")]),
    ]
)
