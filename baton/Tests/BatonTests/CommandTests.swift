import Testing
@testable import Baton

@Test func commands() throws {
    #expect(try Baton.parseAsRoot([]) is Baton)
    #expect(try Baton.parseAsRoot(["setup"]) is SetupCommand)
    #expect(try Baton.parseAsRoot(["apply"]) is Apply)
    #expect(try Baton.parseAsRoot(["status"]) is Status)
    #expect(try Baton.parseAsRoot(["restore"]) is Restore)
}

@Test(arguments: [["--apply"], ["123", "ABC"], ["apply", "123"], ["setup", "--apply"]])
func rejectsLegacySyntax(arguments: [String]) {
    #expect(throws: (any Error).self) { try Baton.parseAsRoot(arguments) }
}
