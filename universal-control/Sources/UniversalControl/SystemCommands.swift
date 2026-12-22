import Darwin
import Foundation
import UniversalControlCore

struct CommandResult {
    let status: Int32
    let output: String
    let error: String

    init(status: Int32, output: String = "", error: String = "") {
        self.status = status
        self.output = output
        self.error = error
    }

    var succeeded: Bool { status == 0 }
}

private final class DataCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func value() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

struct SystemCommands {
    typealias Runner = (_ executable: String, _ arguments: [String]) -> CommandResult

    let launchctl: String
    let lsof: String
    let stat: String
    let sudo: String
    let log: String
    let yabai: String
    private let runner: Runner?
    private let consoleUIDOverride: uid_t?
    private let processIsAliveOverride: ((pid_t) -> Bool)?
    let executablePath: (pid_t) -> String?

    init(
        runner: Runner? = nil,
        consoleUID: uid_t? = nil,
        launchctl: String = "/bin/launchctl",
        lsof: String = "/usr/sbin/lsof",
        stat: String = "/usr/bin/stat",
        sudo: String = "/usr/bin/sudo",
        log: String = "/usr/bin/log",
        yabai: String? = nil,
        processIsAlive: ((pid_t) -> Bool)? = nil,
        executablePath: @escaping (pid_t) -> String? = SystemCommands.processPath
    ) {
        self.launchctl = launchctl
        self.lsof = lsof
        self.stat = stat
        self.sudo = sudo
        self.log = log
        self.yabai = yabai ?? YabaiExecutable.resolve()
        self.runner = runner
        consoleUIDOverride = consoleUID
        processIsAliveOverride = processIsAlive
        self.executablePath = executablePath
    }

    private static func processPath(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
        let count = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard count > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(count)), as: UTF8.self)
    }

    func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        if let runner { return runner(executable, arguments) }

        let process = Process()
        if executable.contains("/") {
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [executable] + arguments
        }
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let outputCollector = DataCollector()
        let errorCollector = DataCollector()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        do {
            try process.run()

            let readers = DispatchGroup()
            readers.enter()
            DispatchQueue.global().async {
                outputCollector.append(outputPipe.fileHandleForReading.readDataToEndOfFile())
                readers.leave()
            }
            readers.enter()
            DispatchQueue.global().async {
                errorCollector.append(errorPipe.fileHandleForReading.readDataToEndOfFile())
                readers.leave()
            }

            process.waitUntilExit()
            readers.wait()
        } catch {
            return CommandResult(status: 127, output: "", error: error.localizedDescription)
        }
        return CommandResult(
            status: process.terminationStatus,
            output: String(data: outputCollector.value(), encoding: .utf8) ?? "",
            error: String(data: errorCollector.value(), encoding: .utf8) ?? ""
        )
    }

    func runAsRoot(_ executable: String, _ arguments: [String]) -> CommandResult {
        run(sudo, [executable] + arguments)
    }

    func authorize() -> CommandResult {
        run(sudo, ["-v"])
    }

    func processIsAlive(_ pid: pid_t) -> Bool {
        if let processIsAliveOverride { return processIsAliveOverride(pid) }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    func consoleUID() -> uid_t? {
        if let consoleUIDOverride { return consoleUIDOverride }
        let result = run(stat, ["-f", "%u", "/dev/console"])
        guard result.succeeded else { return nil }
        return UInt32(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
