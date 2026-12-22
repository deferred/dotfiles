import Darwin
import Foundation
import Testing
@testable import UniversalControlCore

private let policyKey = String(repeating: "a", count: 64)

@Test
func pathSafetyRejectsTraversalAndForeignHomeOwners() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let home = root.appendingPathComponent("home", isDirectory: true)
    let target = home.appendingPathComponent("Library/LaunchAgents/peer")
    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    #expect(PathSafety.hasSafeParentChain(for: target, home: home, owner: getuid()))
    #expect(!PathSafety.hasSafeParentChain(for: target, home: home, owner: getuid() &+ 1))

    let traversal = URL(fileURLWithPath: home.path + "/Library/../elsewhere/peer")
    #expect(!PathSafety.hasSafeParentChain(for: traversal, home: home, owner: getuid()))
}

@Test
func pathSafetyAcceptsTheHandoffSocketPath() {
    let paths = RuntimePaths()

    #expect(PathSafety.hasSafeParentChain(for: paths.handoffSocket, home: paths.home, owner: getuid()))
}

@Test
func pathSafetyAcceptsMacOSTemporaryKeyPaths() {
    let paths = RuntimePaths()
    for path in ["/private/tmp/pairing-key", "/tmp/pairing-key"] {
        let key = URL(fileURLWithPath: path)
        #expect(PathSafety.hasSafeParentChain(for: key, home: paths.home, owner: getuid()))
    }
}

@Test
func pathSafetyRejectsOtherLinksToPrivateTmp() throws {
    let link = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/private/tmp")
    defer { try? FileManager.default.removeItem(at: link) }

    let key = link.appendingPathComponent("pairing-key")
    #expect(!PathSafety.hasSafeParentChain(for: key, home: RuntimePaths().home, owner: getuid()))
}

@Test
func pairingKeyParsingAcceptsOneCaseInsensitiveHexLine() throws {
    let key = try #require(PairingKey.parse(policyKey + "\n"))

    #expect(key.count == 32)
    #expect(PairingKey.parse(policyKey.uppercased()) == key)
    #expect(PairingKey.parse(policyKey + "\n\n") == nil)
    #expect(PairingKey.parse(policyKey + "0") == nil)
    #expect(PairingKey.parse(String(repeating: "g", count: 64)) == nil)
}

@Test
func launchdJobParsingRejectsDuplicateProgramsAndIgnoresArgumentPIDs() throws {
    let valid = "program = /bin/center\narguments = {\n/bin/center\nlisten\n}\npid = 4321\n"
    let job = try #require(LaunchdJob(output: valid))
    #expect(job.matches(executable: "/bin/center", arguments: ["listen"]))
    #expect(job.pid == 4321)

    let duplicate = "program = /foreign\nprogram = /bin/center\narguments = {\n/bin/center\nlisten\n}\npid = 4321\n"
    #expect(LaunchdJob(output: duplicate) == nil)

    let argumentPID = "program = /bin/center\narguments = {\n/bin/center\nlisten\npid = 999\n}\npid = 4321\n"
    let parsed = try #require(LaunchdJob(output: argumentPID))
    #expect(parsed.pid == 4321)
    #expect(parsed.matches(executable: "/bin/center", arguments: ["listen", "pid = 999"]))
}
