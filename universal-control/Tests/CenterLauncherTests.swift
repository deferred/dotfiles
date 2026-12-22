import Foundation
import AppKit
import Testing
@testable import UniversalControl
@testable import UniversalControlCore

@Test
func centerRequestsCreateASeparateApplicationInstance() {
    let configuration = CenterLauncher.openConfiguration(arguments: ["request"])

    #expect(configuration.createsNewApplicationInstance)
    #expect(!configuration.activates)
    #expect(configuration.arguments == ["request"])
}

@Test
func centerRequestsUsePrivateUniqueReceipts() throws {
    let paths = RuntimePaths(home: FileManager.default.temporaryDirectory)
    let key = Data(repeating: 1, count: 32)
    let peer = try Peer(direction: .west, host: "127.0.0.1", key: key)
    var receivedArguments: [String] = []
    let launcher = CenterLauncher(paths: paths) { arguments in
        receivedArguments = arguments
        try Data(arguments[4].utf8).write(to: URL(fileURLWithPath: arguments[3]))
    }

    try launcher.request(.ping, peer: peer, deadline: Date().addingTimeInterval(1))
    #expect(receivedArguments[0] == "request")
    #expect(receivedArguments[1] == "ping")
    #expect(receivedArguments[2] == "west")
    #expect(receivedArguments[4].isEmpty == false)
    #expect(FileManager.default.fileExists(atPath: receivedArguments[3]) == false)
}

@Test
func centerRejectsAStaleReceipt() throws {
    let paths = RuntimePaths(home: FileManager.default.temporaryDirectory)
    let key = Data(repeating: 1, count: 32)
    let peer = try Peer(direction: .west, host: "127.0.0.1", key: key)
    let launcher = CenterLauncher(paths: paths) { arguments in
        try Data("stale".utf8).write(to: URL(fileURLWithPath: arguments[3]))
    }

    #expect(throws: CenterLauncherError.invalidReceipt) {
        try launcher.request(.ping, peer: peer, deadline: Date().addingTimeInterval(1))
    }
}
