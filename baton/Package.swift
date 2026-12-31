// swift-tools-version: 6.0
import PackageDescription

let tools = "/Library/Developer/CommandLineTools"
let testingLib = "\(tools)/Library/Developer/usr/lib"
let usesCommandLineTools = Context.environment["SDKROOT"]?.hasPrefix("\(tools)/") == true

let package = Package(
    name: "Baton",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "baton", targets: ["Baton"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        .package(url: "https://github.com/swiftlang/swift-testing.git", .upToNextMinor(from: "6.3.2")),
    ],
    targets: [
        .target(name: "BatonCore"),
        .executableTarget(name: "Baton", dependencies: [
            "BatonCore", .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        .testTarget(name: "BatonTests", dependencies: [
            "Baton", "BatonCore", .product(name: "Testing", package: "swift-testing"),
        ], linkerSettings: usesCommandLineTools ? [
            .unsafeFlags(["-L\(testingLib)", "-Xlinker", "-rpath", "-Xlinker", testingLib])
        ] : []),
    ]
)
