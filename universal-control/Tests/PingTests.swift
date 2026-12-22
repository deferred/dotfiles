import Darwin
import Foundation
import Testing
@testable import UniversalControl
@testable import UniversalControlCore

private enum PingTestError: Error {
    case unreachable
}

@Test
func pingAllSkipsOnlyUnconfiguredDirections() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = RuntimePaths(home: root)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)
    let ping = PingController(paths: paths) { _, _, _ in }
    #expect(!ping.run(.all).succeeded)

    let west = try Peer(direction: .west, host: "peer.example", key: Data(repeating: 1, count: 32))
    let url = paths.peerURL(for: .west)
    try west.serialized.write(to: url)
    try #require(chmod(url.path, 0o600) == 0)
    #expect(ping.run(.all).succeeded)
    #expect(!ping.run(.east).succeeded)

    try Data("invalid".utf8).write(to: paths.peerURL(for: .east))
    #expect(!ping.run(.all).succeeded)
}

@Test
func pingAllReportsReachableAndUnreachablePeers() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = RuntimePaths(home: root)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)

    for direction in PeerDirection.allCases {
        let peer = try Peer(direction: direction, host: "peer.example", key: Data(repeating: 1, count: 32))
        let url = paths.peerURL(for: direction)
        try peer.serialized.write(to: url)
        try #require(chmod(url.path, 0o600) == 0)
    }

    let report = PingController(paths: paths) { _, peer, _ in
        if peer.direction == .east { throw PingTestError.unreachable }
    }.run(.all)

    #expect(report.checked == 2)
    #expect(report.reachable == [.west])
    #expect(report.failures.count == 1)
    #expect(report.failures.first?.direction == .east)
    #expect(!report.succeeded)
}
