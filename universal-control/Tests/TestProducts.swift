import Foundation

func testProductURL(_ name: String) throws -> URL {
    let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    #if DEBUG
    let configuration = "debug"
    #else
    let configuration = "release"
    #endif
    let candidate = packageRoot
        .appendingPathComponent(".build")
        .appendingPathComponent(configuration)
        .appendingPathComponent(name)
    guard FileManager.default.isExecutableFile(atPath: candidate.path) else {
        throw CocoaError(.fileNoSuchFile)
    }
    return candidate
}
