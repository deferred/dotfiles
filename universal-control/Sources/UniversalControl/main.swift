import ArgumentParser
import Foundation

func validationFailure() -> Never {
    FileHandle.standardError.write(Data("Usage: universal-control <command>\n".utf8))
    exit(ExitCode.validationFailure.rawValue)
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.isEmpty {
    validationFailure()
}

if arguments.contains("--help") || arguments.contains("-h") {
    if arguments.count == 1 {
        print(UniversalControlCommand.helpMessage())
        exit(EXIT_SUCCESS)
    }
    guard let commandName = arguments.first,
          let command = UniversalControlCommand.commandType(named: commandName) else {
        validationFailure()
    }
    print(UniversalControlCommand.helpMessage(for: command))
    exit(EXIT_SUCCESS)
}

do {
    var command = try UniversalControlCommand.parseAsRoot(arguments)
    try command.run()
} catch is CleanExit {
    print(UniversalControlCommand.helpMessage())
    exit(EXIT_SUCCESS)
} catch let failure as UniversalControlFailure {
    FileHandle.standardError.write(Data("universal-control: \(failure.message)\n".utf8))
    exit(EXIT_FAILURE)
} catch let code as ExitCode {
    if code.rawValue == ExitCode.validationFailure.rawValue {
        validationFailure()
    }
    exit(code.rawValue)
} catch {
    validationFailure()
}
