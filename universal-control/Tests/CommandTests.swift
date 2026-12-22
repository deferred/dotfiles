import Darwin
import Foundation
import ArgumentParser
import Testing
@testable import UniversalControl
@testable import UniversalControlCore

@Test
func processRunnerDrainsLargeOutputFromBothStreams() {
    let result = SystemCommands().run(
        "/bin/sh",
        ["-c", "printf '%*s' 131072 ''; printf '%*s' 131072 '' >&2"]
    )

    #expect(result.status == 0)
    #expect(result.output.utf8.count == 131072)
    #expect(result.error.utf8.count == 131072)
}

@Test
func receiverServiceIsDistinctFromLocalCentering() throws {
    #expect(try Start.parse(["receiver"]).component == .receiver)
    #expect(try Stop.parse(["receiver"]).component == .receiver)
    #expect(try Restart.parse(["receiver"]).component == .receiver)
    #expect(try runCLI(["center", "--help"]).status == 0)
    for action in ["start", "stop", "restart"] {
        #expect(try runCLI([action, "center"]).status == 64)
    }
}

@Test
func pairRejectsAnInvalidHostAsAUsageError() throws {
    var command = try Pair.parse(["west", "bad!host"])

    do {
        try command.run()
        Issue.record("pair unexpectedly accepted an invalid host")
    } catch let error as ExitCode {
        #expect(error.rawValue == 64)
    }
}

@Test
func peerHostValidationAcceptsSupportedCharactersOnly() {
    #expect(Peer.isValidHost("peer.example:49372"))
    #expect(!Peer.isValidHost("bad!host"))
}

@Test
func logsShowUsesTheUniversalControlServicePredicate() throws {
    var calls = [(String, [String])]()
    let commands = SystemCommands(
        runner: { executable, arguments in
            calls.append((executable, arguments))
            return CommandResult(status: 0, output: "matching log\n")
        },
        log: "/fake/log"
    )

    let output = try LogController(commands: commands).show()

    #expect(output == "matching log\n")
    #expect(LogController.predicate ==
        "subsystem == \"local.universal-control\" AND category != \"client\"")
    #expect(calls.count == 1)
    #expect(calls.first?.0 == "/fake/log")
    #expect(calls.first?.1 == [
        "show",
        "--last", "10m",
        "--style", "compact",
        "--predicate", LogController.predicate,
    ])
}

@Test
func logsFollowUsesTheSamePredicateAndAcceptsInterrupt() throws {
    var call: (String, [String])?
    let commands = SystemCommands(log: "/fake/log")
    let controller = LogController(commands: commands) { executable, arguments in
        call = (executable, arguments)
        return 2
    }

    try controller.follow()

    #expect(call?.0 == "/fake/log")
    #expect(call?.1 == [
        "stream",
        "--style", "compact",
        "--predicate", LogController.predicate,
    ])
}

private func runCLI(_ arguments: [String]) throws -> (status: Int32, output: String, error: String) {
    let process = Process()
    process.executableURL = try testProductURL("universal-control")
    process.arguments = arguments
    let output = Pipe()
    let error = Pipe()
    process.standardOutput = output
    process.standardError = error
    try process.run()
    process.waitUntilExit()
    return (
        status: process.terminationStatus,
        output: String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "",
        error: String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    )
}

@Test
func cliValidatesCommandNamesBeforeHelpAndPrintsUsageOnValidationFailure() throws {
    let rootHelp = try runCLI(["--help"])
    #expect(rootHelp.status == 0)
    #expect(!rootHelp.output.isEmpty)

    let commandHelp = try runCLI(["move", "north", "--help"])
    #expect(commandHelp.status == 0)
    #expect(!commandHelp.output.contains("north"))
    #expect(try runCLI(["--bogus", "--help"]).status == 64)

    let unknown = try runCLI(["unknown"])
    #expect(unknown.status == 64)

    let unknownHelp = try runCLI(["unknown", "--help"])
    #expect(unknownHelp.status == 64)
    #expect(unknownHelp.output.isEmpty)
    #expect(unknownHelp.error.contains("Usage: universal-control"))

    let badHost = try runCLI(["pair", "west", "bad!host"])
    #expect(badHost.status == 64)
    #expect(badHost.error.contains("Usage: universal-control"))
    #expect(!badHost.error.contains("bad!host"))

    let secret = String(repeating: "a", count: 64)
    let positionalSecret = try runCLI(["pair", "west", "peer.example", secret])
    #expect(positionalSecret.status == 64)
    #expect(!positionalSecret.error.contains(secret))
}

@Test
func centerCommandRunsArrivalAndReportsItsFailure() throws {
    var command = Center()
    var called = false
    try command.run(arrival: { called = true })
    #expect(called)

    do {
        try command.run(arrival: { throw LifecycleError.inspectionFailed("arrival failed") })
        Issue.record("center unexpectedly ignored an arrival failure")
    } catch {
        #expect(error.localizedDescription.contains("arrival"))
    }
}

@Test(arguments: [false, true])
func hiddenInputRefusesSecretsWhenEchoCannotBeDisabled(hasTerminal: Bool) {
    var readInputCalled = false
    let result = HiddenInput.read(
        prompt: "Pair key: ",
        getTerminal: {
            guard hasTerminal else { return nil }
            var value = termios()
            value.c_lflag = tcflag_t(ECHO)
            return value
        },
        setTerminal: { _ in false },
        readInput: {
            readInputCalled = true
            return "secret"
        },
        writeOutput: { _ in Issue.record("prompted without disabling echo") }
    )

    #expect(result == nil)
    #expect(!readInputCalled)
}
