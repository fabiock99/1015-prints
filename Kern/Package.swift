// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kern",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SelphyCore", targets: ["SelphyCore"]),
        .library(name: "SelphyPrinting", targets: ["SelphyPrinting"]),
    ],
    targets: [
        // Always optimised: collages and tests are several times faster, also in the debug build.
        .target(name: "SelphyCore", swiftSettings: [.unsafeFlags(["-O"])]),
        // The way to the print system, from selphyC1500print (MIT).
        .target(name: "CPrintQueue", linkerSettings: [.linkedLibrary("cups")]),
        .target(name: "SelphyPrinting", dependencies: ["SelphyCore", "CPrintQueue"]),
        .testTarget(name: "SelphyCoreTests", dependencies: ["SelphyCore"]),
        .testTarget(name: "SelphyPrintingTests", dependencies: ["SelphyPrinting"]),
    ]
)
