// swift-tools-version: 6.0

import PackageDescription

let tools = "/Library/Developer/CommandLineTools"
let testingLib = "\(tools)/Library/Developer/usr/lib"
let usesCommandLineTools = Context.environment["SDKROOT"]?.hasPrefix("\(tools)/") == true

let package = Package(
    name: "UniversalControl",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "universal-control", targets: ["UniversalControl"]),
        .executable(name: "local.universal-control.receiver", targets: ["UniversalControlReceiver"]),
        .executable(name: "universal-control-handoff", targets: ["UniversalControlHandoff"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        .package(url: "https://github.com/swiftlang/swift-testing.git", .upToNextMinor(from: "6.3.2")),
    ],
    targets: [
        .executableTarget(
            name: "UniversalControl",
            dependencies: [
                "UniversalControlCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/UniversalControl",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .target(
            name: "UniversalControlCore",
            path: "Sources/UniversalControlCore",
            linkerSettings: [.linkedFramework("CoreGraphics")]
        ),
        .executableTarget(
            name: "UniversalControlReceiver",
            dependencies: ["UniversalControlCore"],
            path: "Sources/UniversalControlReceiver",
            linkerSettings: [.linkedFramework("CoreGraphics")]
        ),
        .executableTarget(
            name: "UniversalControlHandoff",
            path: "Sources/UniversalControlHandoff",
            cSettings: [.unsafeFlags(["-std=c17"])],
            linkerSettings: [.linkedFramework("CoreGraphics")]
        ),
        .testTarget(
            name: "UniversalControlTests",
            dependencies: [
                "UniversalControl",
                "UniversalControlCore",
                "UniversalControlReceiver",
                .product(name: "Testing", package: "swift-testing"),
            ],
            path: "Tests",
            exclude: ["universal_control_handoff_helper_test.c"],
            linkerSettings: usesCommandLineTools ? [
                .unsafeFlags(["-L\(testingLib)", "-Xlinker", "-rpath", "-Xlinker", testingLib])
            ] : []
        ),
    ]
)
