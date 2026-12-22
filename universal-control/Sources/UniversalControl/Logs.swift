import Darwin
import Foundation

enum LogsError: Error, LocalizedError {
    case queryFailed
    case streamFailed
    case startFailed

    var errorDescription: String? {
        switch self {
        case .queryFailed: "could not read Universal Control logs"
        case .streamFailed: "the Universal Control log stream failed"
        case .startFailed: "could not start the Universal Control log stream"
        }
    }
}

struct LogController {
    typealias Streamer = (_ executable: String, _ arguments: [String]) throws -> Int32

    static let subsystem = "local.universal-control"
    static let predicate = "subsystem == \"local.universal-control\" AND category != \"client\""

    let commands: SystemCommands
    private let streamer: Streamer

    init(commands: SystemCommands, streamer: @escaping Streamer = LogController.runStream) {
        self.commands = commands
        self.streamer = streamer
    }

    func show() throws -> String {
        let result = commands.run(commands.log, [
            "show",
            "--last", "10m",
            "--style", "compact",
            "--predicate", Self.predicate,
        ])
        guard result.succeeded else { throw LogsError.queryFailed }
        return result.output
    }

    func follow() throws {
        let status = try streamer(commands.log, [
            "stream",
            "--style", "compact",
            "--predicate", Self.predicate,
        ])
        guard status == 0 || status == SIGINT else { throw LogsError.streamFailed }
    }

    private static func runStream(_ executable: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError
        do {
            try process.run()
        } catch {
            throw LogsError.startFailed
        }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
