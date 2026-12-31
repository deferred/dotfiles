import Testing
@testable import Baton

@Test func noArgumentsShowHelp() throws {
    var command = try Baton.parseAsRoot([])
    let exit = try #require(throws: (any Error).self) { try command.run() }
    #expect(Baton.exitCode(for: exit) == .success)
    #expect(Baton.fullMessage(for: exit) == Baton.helpMessage())
}

@Test func commands() throws {
    #expect(try Baton.parseAsRoot(["setup"]) is SetupCommand)
    #expect(try (Baton.parseAsRoot(["start"]) as? Start)?.agent == false)
    #expect(try (Baton.parseAsRoot(["start", "--agent"]) as? Start)?.agent == true)
    #expect(try Baton.parseAsRoot(["stop"]) is Stop)
    #expect(try (Baton.parseAsRoot(["status"]) as? Status)?.watch == false)
    #expect(try (Baton.parseAsRoot(["status", "--watch"]) as? Status)?.watch == true)
    #expect(try (Baton.parseAsRoot(["status", "-w"]) as? Status)?.watch == true)
}

@Test(arguments: [["apply"], ["apply", "--agent"], ["restore"], ["--apply"], ["123", "ABC"],
                  ["start", "123"], ["setup", "--apply"], ["setup", "A42"], ["status", "A42"],
                  ["stop", "A42"], ["--agent"], ["start", "--agent", "A42"], ["--watch"],
                  ["status", "--agent"], ["start", "-w"]])
func rejectsLegacySyntax(arguments: [String]) {
    #expect(throws: (any Error).self) { try Baton.parseAsRoot(arguments) }
}
