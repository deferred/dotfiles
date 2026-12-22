import Darwin
import Foundation

public struct LaunchdJob: Equatable, Sendable {
    public let program: String
    public let arguments: [String]
    public let pid: pid_t?

    public init?(output: String) {
        var program: String?
        var programCount = 0
        var arguments = [String]()
        var argumentBlocks = 0
        var readingArguments = false
        var pid: pid_t?
        var sawPID = false

        for rawLine in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if readingArguments {
                if line == "}" {
                    readingArguments = false
                } else {
                    arguments.append(line)
                }
            } else if line == "arguments = {" {
                readingArguments = true
                argumentBlocks += 1
            } else if line.hasPrefix("program = ") {
                program = String(line.dropFirst("program = ".count))
                programCount += 1
            } else if line.hasPrefix("pid = "), !sawPID {
                sawPID = true
                if let value = Int32(String(line.dropFirst("pid = ".count))), value > 0 {
                    pid = value
                }
            }
        }

        guard !readingArguments,
              argumentBlocks == 1,
              programCount == 1,
              let program
        else { return nil }
        self.program = program
        self.arguments = arguments
        self.pid = pid
    }

    public func matches(executable: String, arguments expected: [String]) -> Bool {
        program == executable && arguments == [executable] + expected
    }
}
