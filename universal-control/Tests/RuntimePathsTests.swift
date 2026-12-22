import Darwin
import Foundation
import Testing
@testable import UniversalControlCore

private let testKey = String(repeating: "a", count: 64)

@Test
func readsTheExistingPeerFixtureFormat() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = RuntimePaths(home: root)
    try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)
    let file = paths.peerURL(for: .west)
    try Data("peer.example\n\(testKey)\n".utf8).write(to: file)
    try #require(chmod(file.path, 0o600) == 0)

    let peer = try #require(try Peer.load(direction: .west, from: paths, owner: getuid()))
    #expect(peer.host == "peer.example")
    #expect(peer.keyHex == testKey)
    try FileManager.default.removeItem(at: root)
}

@Test
func peerLoadingRejectsAFifoWithoutBlocking() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = RuntimePaths(home: root)
    try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)
    let fifo = paths.peerURL(for: .west)
    try #require(mkfifo(fifo.path, 0o600) == 0)
    try #require(chmod(fifo.path, 0o600) == 0)

    do {
        _ = try Peer.load(direction: .west, from: paths, owner: getuid())
        Issue.record("FIFO peer unexpectedly loaded")
    } catch {
        #expect((error as? PeerError) == .notRegular(.west))
    }
    try FileManager.default.removeItem(at: root)
}

@Test
func rejectsUnsafePeerFilesBeforeReadingSecrets() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = RuntimePaths(home: root)
    try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)
    let secret = paths.runtimeDirectory.appendingPathComponent("secret")
    let peerFile = paths.peerURL(for: .east)
    try Data("peer.example\n\(testKey)\n".utf8).write(to: secret)
    try FileManager.default.createSymbolicLink(at: peerFile, withDestinationURL: secret)

    do {
        _ = try Peer.load(direction: .east, from: paths, owner: getuid())
        Issue.record("unsafe peer unexpectedly loaded")
    } catch {
        #expect(error is PeerError)
        #expect(!String(describing: error).contains(testKey))
    }
    try FileManager.default.removeItem(at: root)
}
