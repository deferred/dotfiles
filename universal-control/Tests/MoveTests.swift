import Darwin
import Foundation
import Testing
@testable import UniversalControl
@testable import UniversalControlCore

private let moveKey = String(repeating: "a", count: 64)

private enum MoveTestError: Error, LocalizedError {
    case arrival

    var errorDescription: String? { "arrival failed" }
}

private final class MoveFixture {
    enum Neighbor {
        case display
        case edge
        case malformed
        case failure
    }

    let root: URL
    let paths: RuntimePaths
    var neighbor = Neighbor.display
    var pointer = "local\n"
    var validationStatus: Int32 = 0
    var readyStatus: Int32 = 0
    var stageStatus: Int32 = 0
    var moveStatus: Int32 = 0
    var returnStatus: Int32 = 0
    var keyboardStatus: Int32 = 0
    var keyboardConfirmed = false
    var currentDisplayID = 42
    var returnStarted: DispatchSemaphore?
    var releaseReturn: DispatchSemaphore?
    var events = [String]()
    private let eventLock = NSLock()

    init(client: Bool = true) throws {
        let identifier = String(UUID().uuidString.prefix(8))
        root = URL(fileURLWithPath: "/private/var/tmp/m-\(identifier)")
        paths = RuntimePaths(home: root.appendingPathComponent("home"))
        try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)
        if client { try writeExecutable(paths.handoffClient) }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func inventory() throws -> LifecycleInventory {
        try LifecycleInventory(paths: paths, commands: commands())
    }

    func commands() -> SystemCommands {
        SystemCommands(
            runner: { [self] executable, arguments in
                record("\(executable) \(arguments.joined(separator: " "))")
                if executable == "/fake/yabai" { return yabai(arguments) }
                if executable == paths.handoffClient.path { return client(arguments) }
                if executable == paths.centerBinary.path, arguments.first == "validate" {
                    return CommandResult(status: validationStatus)
                }
                return CommandResult(status: 0)
            },
            consoleUID: getuid(),
            yabai: "/fake/yabai"
        )
    }

    func writePeer(_ direction: PeerDirection) throws {
        try Data("peer.example\n\(moveKey)\n".utf8).write(to: paths.peerURL(for: direction))
        try #require(chmod(paths.peerURL(for: direction).path, 0o600) == 0)
    }

    func removeRuntime() throws {
        try FileManager.default.removeItem(at: paths.runtimeDirectory)
    }

    private func yabai(_ arguments: [String]) -> CommandResult {
        if arguments == ["-m", "query", "--displays", "--display", "west"] ||
            arguments == ["-m", "query", "--displays", "--display", "east"] {
            switch neighbor {
            case .display: return CommandResult(status: 0, output: "{\"id\":42}\n")
            case .edge: return CommandResult(status: 1, error: "could not locate a \(arguments.last!)ward display.\n")
            case .malformed: return CommandResult(status: 0, output: "{}\n")
            case .failure: return CommandResult(status: 1, error: "unexpected yabai failure.\n")
            }
        }
        if arguments == ["-m", "query", "--displays", "--display"] {
            return CommandResult(status: 0, output: "{\"id\":\(currentDisplayID)}\n")
        }
        if arguments.count == 4, arguments[0] == "-m", arguments[1] == "display", arguments[2] == "--focus" {
            return CommandResult(status: 0)
        }
        return CommandResult(status: 64, error: "unexpected yabai command")
    }

    private func client(_ arguments: [String]) -> CommandResult {
        switch arguments {
        case ["status"]:
            return CommandResult(status: 0, output: pointer)
        case ["ready"]:
            return CommandResult(status: readyStatus)
        case let values where values.first?.hasPrefix("stage-") == true:
            return CommandResult(status: stageStatus)
        case ["west"], ["east"]:
            return CommandResult(status: moveStatus, output: moveStatus == 0 ? "Handoff confirmed\n" : "")
        case ["return-west"], ["return-east"]:
            if arguments == ["return-east"], let returnStarted {
                returnStarted.signal()
                releaseReturn?.wait()
            }
            return CommandResult(status: returnStatus)
        case ["focus-local"], ["focus-remote"]:
            keyboardConfirmed = keyboardStatus == 0
            return CommandResult(status: keyboardStatus, output: keyboardStatus == 0 ? "Keyboard handoff confirmed\n" : "")
        default:
            return CommandResult(status: 64, error: "unexpected handoff command")
        }
    }

    private func writeExecutable(_ url: URL) throws {
        try Data("client".utf8).write(to: url)
        try #require(chmod(url.path, 0o755) == 0)
    }

    private func record(_ event: String) {
        eventLock.lock()
        events.append(event)
        eventLock.unlock()
    }
}

private final class ConcurrentMove: @unchecked Sendable {
    let controller: MoveController
    let finished = DispatchSemaphore(value: 0)
    var result: Result<String, Error>?

    init(controller: MoveController) {
        self.controller = controller
    }

    func start(direction: PeerDirection) {
        Thread.detachNewThread { [self] in
            do {
                result = .success(try controller.perform(direction: direction))
            } catch {
                result = .failure(error)
            }
            finished.signal()
        }
    }
}

@Test
func localDisplayTakesPrecedenceOverHandoff() throws {
    let fixture = try MoveFixture()
    let controller = MoveController(inventory: try fixture.inventory())

    _ = try controller.perform(direction: .west)

    #expect(fixture.events.contains("/fake/yabai -m display --focus west"))
    #expect(!fixture.events.contains { $0.contains(fixture.paths.handoffClient.path) && $0.hasSuffix(" west") })
}

@Test
func localNavigationWorksWithoutTheRuntime() throws {
    let fixture = try MoveFixture(client: false)
    try fixture.removeRuntime()
    let controller = MoveController(inventory: try fixture.inventory())

    _ = try controller.perform(direction: .east)

    #expect(fixture.events.contains("/fake/yabai -m display --focus east"))
}

@Test
func malformedLocalDisplayLookupStopsBeforeCrossing() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .malformed
    let controller = MoveController(inventory: try fixture.inventory())

    do {
        _ = try controller.perform(direction: .west)
        Issue.record("malformed display lookup unexpectedly succeeded")
    } catch {
        #expect(error.localizedDescription == "invalid display lookup result")
    }
    #expect(!fixture.events.contains { $0.contains(fixture.paths.handoffClient.path) && $0.hasSuffix(" west") })
    #expect(!fixture.events.contains { $0.contains("stage-west") })
}

@Test
func nonNeighborYabaiFailureStopsBeforeCrossing() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .failure
    let controller = MoveController(inventory: try fixture.inventory())

    do {
        _ = try controller.perform(direction: .west)
        Issue.record("unexpected Yabai failure succeeded")
    } catch {
        #expect(error.localizedDescription.contains("unexpected yabai failure."))
    }
    #expect(!fixture.events.contains { $0.contains(fixture.paths.handoffClient.path) && $0.hasSuffix(" west") })
}

@Test
func unknownPointerStateStopsBeforeMoving() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "unknown\n"
    let controller = MoveController(inventory: try fixture.inventory())

    do {
        _ = try controller.perform(direction: .west)
        Issue.record("unknown pointer state unexpectedly succeeded")
    } catch {
        #expect(error.localizedDescription == "could not read pointer state")
    }
    #expect(!fixture.events.contains { $0.contains("focus") })
}

@Test
func unpairedOuterEdgeDoesNotMove() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .edge
    let controller = MoveController(inventory: try fixture.inventory())

    let output = try controller.perform(direction: .west)

    #expect(output.isEmpty)
    #expect(!fixture.events.contains { $0.contains(fixture.paths.handoffClient.path) && $0.hasSuffix(" west") })
}

@Test
func pairedOuterEdgeStagesBeforeCrossingAndFinishesBothTransfers() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .edge
    try fixture.writePeer(.west)
    var requests = [(CenterAction, PeerDirection)]()
    let controller = MoveController(
        inventory: try fixture.inventory(),
        centerRequest: { action, peer, _ in
            #expect(fixture.keyboardConfirmed)
            requests.append((action, peer.direction))
            return .completed
        }
    )

    let output = try controller.perform(direction: .west)

    #expect(output == "Keyboard handoff confirmed\n")
    #expect(requests.count == 1)
    #expect(requests.first?.0 == .send)
    #expect(requests.first?.1 == .west)
    #expect(fixture.events.contains { $0.contains("validate west") })
    #expect(fixture.events.contains { $0.contains("ready") })
    #expect(fixture.events.contains { $0.contains("stage-west 42") })
    #expect(fixture.events.contains { $0.hasSuffix(" west") })
    #expect(fixture.events.contains { $0.hasSuffix("focus-remote") })
}

@Test
func peerValidationHappensBeforeStaging() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .edge
    fixture.validationStatus = 1
    try fixture.writePeer(.west)
    let controller = MoveController(inventory: try fixture.inventory())

    do {
        _ = try controller.perform(direction: .west)
        Issue.record("a rejected peer unexpectedly crossed")
    } catch {
        #expect(error.localizedDescription == "the west peer rejected the handoff")
    }
    #expect(!fixture.events.contains { $0.hasSuffix("ready") })
    #expect(!fixture.events.contains { $0.contains("stage-west") })
}

@Test
func movementUsesTheCurrentDisplayAfterAChange() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .edge
    fixture.currentDisplayID = 84
    try fixture.writePeer(.west)
    let controller = MoveController(
        inventory: try fixture.inventory(),
        centerRequest: { _, _, _ in .completed }
    )

    _ = try controller.perform(direction: .west)

    #expect(fixture.events.contains { $0.hasSuffix("stage-west 84") })
}

@Test
func failedCrossingDoesNotStartArrivalOrKeyboardTransfer() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .edge
    fixture.moveStatus = 1
    try fixture.writePeer(.west)
    var requests = 0
    let controller = MoveController(
        inventory: try fixture.inventory(),
        centerRequest: { _, _, _ in requests += 1; return .completed }
    )

    do {
        _ = try controller.perform(direction: .west)
        Issue.record("failed crossing unexpectedly succeeded")
    } catch {
        #expect(error.localizedDescription.contains("could not cross"))
    }
    #expect(requests == 0)
    #expect(!fixture.events.contains { $0.hasSuffix("focus-remote") })
}

@Test
func arrivalFailureStillAttemptsRemoteKeyboardTransfer() throws {
    let fixture = try MoveFixture()
    fixture.neighbor = .edge
    try fixture.writePeer(.west)
    let controller = MoveController(
        inventory: try fixture.inventory(),
        centerRequest: { _, _, _ in throw MoveTestError.arrival }
    )

    do {
        _ = try controller.perform(direction: .west)
        Issue.record("arrival failure unexpectedly succeeded")
    } catch {
        #expect(error.localizedDescription.contains("destination arrival failed"))
    }
    #expect(fixture.events.contains { $0.hasSuffix("focus-remote") })
}

@Test
func remoteReturnRunsArrivalAndLocalKeyboardTransfer() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    var arrivalCalls = 0
    let controller = MoveController(
        inventory: try fixture.inventory(),
        arrival: { _ in
            #expect(fixture.keyboardConfirmed)
            arrivalCalls += 1
        }
    )

    _ = try controller.perform(direction: .east)

    #expect(arrivalCalls == 1)
    #expect(fixture.events.contains { $0.hasSuffix("return-east") })
    #expect(fixture.events.contains { $0.hasSuffix("focus-local") })
    #expect(!fixture.events.contains { $0.contains("/fake/yabai") })
}

@Test
func moveBetweenDisplaysOnWestPeerSkipsThePointerSweep() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    try fixture.writePeer(.west)
    var destinations = [PeerDirection]()
    let controller = MoveController(
        inventory: try fixture.inventory(),
        arrival: { _ in Issue.record("unexpected local arrival") },
        centerRequest: { action, peer, _ in
            #expect(action == .west)
            #expect(fixture.keyboardConfirmed)
            destinations.append(peer.direction)
            return .completed
        }
    )

    _ = try controller.perform(direction: .west)

    #expect(destinations == [.west])
    #expect(!fixture.events.contains { $0.hasSuffix("return-west") })
    #expect(fixture.events.contains { $0.hasSuffix("focus-remote") })
    #expect(!fixture.events.contains { $0.hasSuffix("focus-local") })
}

@Test
func westEdgeOnWestPeerStopsWithoutCrossing() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    try fixture.writePeer(.west)
    let controller = MoveController(
        inventory: try fixture.inventory(),
        centerRequest: { _, _, _ in .edge }
    )

    _ = try controller.perform(direction: .west)

    #expect(!fixture.events.contains { $0.contains("return-") })
}

@Test
func movingTowardTheOwnerStopsAtTheExternalDisplayBeforeReturning() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    try fixture.writePeer(.west)
    var arrivals = 0
    var moves = 0
    let controller = MoveController(
        inventory: try fixture.inventory(),
        arrival: { _ in arrivals += 1 },
        centerRequest: { action, peer, _ in
            #expect(action == .east)
            #expect(peer.direction == .west)
            moves += 1
            return moves == 1 ? .completed : .edge
        }
    )

    _ = try controller.perform(direction: .east)
    #expect(moves == 1)
    #expect(arrivals == 0)
    #expect(!fixture.events.contains { $0.hasSuffix("return-east") })

    _ = try controller.perform(direction: .east)
    #expect(moves == 2)
    #expect(fixture.events.contains { $0.hasSuffix("return-east") })
    #expect(arrivals == 1)
}

@Test
func failedDisplayRequestDoesNotCrossToTheOwner() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    try fixture.writePeer(.west)
    let controller = MoveController(
        inventory: try fixture.inventory(),
        centerRequest: { _, _, _ in throw MoveTestError.arrival }
    )

    #expect(throws: MoveTestError.self) { try controller.perform(direction: .east) }
    #expect(!fixture.events.contains { $0.hasSuffix("return-east") })
}

@Test
func unpairedRemoteBoundaryIsASuccessWithoutArrival() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    fixture.returnStatus = 2
    var arrivalCalls = 0
    let controller = MoveController(
        inventory: try fixture.inventory(),
        arrival: { _ in arrivalCalls += 1 }
    )

    let output = try controller.perform(direction: .west)

    #expect(output.isEmpty)
    #expect(arrivalCalls == 0)
    #expect(!fixture.events.contains { $0.hasSuffix("focus-local") })
}

@Test
func secondMoveWaitsForTheActiveReturnAndReadsCurrentPointerState() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    fixture.returnStarted = DispatchSemaphore(value: 0)
    fixture.releaseReturn = DispatchSemaphore(value: 0)
    let first = ConcurrentMove(controller: MoveController(inventory: try fixture.inventory(), arrival: { _ in }))
    let second = ConcurrentMove(controller: MoveController(inventory: try fixture.inventory(), arrival: { _ in }))

    first.start(direction: .east)
    #expect(fixture.returnStarted?.wait(timeout: .now() + 1) == .success)
    fixture.pointer = "local\n"
    second.start(direction: .east)
    #expect(second.finished.wait(timeout: .now()) == .timedOut)

    fixture.releaseReturn?.signal()
    #expect(first.finished.wait(timeout: .now() + 2) == .success)
    #expect(second.finished.wait(timeout: .now() + 2) == .success)
    #expect(first.result != nil)
    #expect(second.result != nil)
    #expect(fixture.events.contains("/fake/yabai -m display --focus east"))
}

@Test
func arrivalAndKeyboardFailuresAreBothReportedAfterReturn() throws {
    let fixture = try MoveFixture()
    fixture.pointer = "remote\n"
    fixture.keyboardStatus = 1
    let controller = MoveController(
        inventory: try fixture.inventory(),
        arrival: { _ in throw MoveTestError.arrival }
    )

    do {
        _ = try controller.perform(direction: .west)
        Issue.record("partial return unexpectedly succeeded")
    } catch {
        #expect(error.localizedDescription.contains("destination arrival failed"))
        #expect(error.localizedDescription.contains("keyboard transfer failed"))
    }
    #expect(fixture.events.contains { $0.hasSuffix("focus-local") })
}
