import Foundation
import Synchronization

enum Tool {
    static func run(_ name: String, _ arguments: [String], timeout: Double = 4) throws -> String {
        try autoreleasepool { try execute(name, arguments, timeout: timeout) }
    }

    private static func execute(_ name: String, _ arguments: [String], timeout: Double) throws -> String {
        let command = ([name] + arguments).joined(separator: " ")
        let process = Process()
        process.executableURL = URL(filePath: name.hasPrefix("/") ? name : "/usr/bin/env")
        process.arguments = name.hasPrefix("/") ? arguments : [name] + arguments
        process.standardInput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        let pipe = Pipe()
        process.standardOutput = pipe
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() }
        catch { throw Failure("Cannot start \(command): \(error.localizedDescription)") }
        let output = Mutex<Data>(Data())
        let diagnostic = Mutex<Data>(Data())
        let readers = DispatchGroup()
        DispatchQueue.global().async(group: readers) {
            var detail = Data()
            let handle = errors.fileHandleForReading
            while let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty {
                detail.append(chunk.prefix(512 - detail.count))
            }
            diagnostic.withLock { $0 = detail }
        }
        DispatchQueue.global().async(group: readers) {
            let data = try? pipe.fileHandleForReading.readToEnd()
            output.withLock { $0 = data ?? Data() }
        }
        let deadline = DispatchTime.now() + timeout
        guard finished.wait(timeout: deadline) == .success, readers.wait(timeout: deadline) == .success else {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            throw Failure("\(command) timed out after \(timeout)s")
        }
        guard process.terminationStatus == 0 else {
            let reason = process.terminationReason == .uncaughtSignal ? "signal" : "exit"
            let detail = String(decoding: diagnostic.withLock { $0 }, as: UTF8.self).split(whereSeparator: \.isNewline).first
            throw Failure("\(command) failed (\(reason) \(process.terminationStatus))\(detail.map { ": " + $0 } ?? "")")
        }
        guard let text = String(data: output.withLock { $0 }, encoding: .utf8) else {
            throw Failure("\(command) returned invalid UTF-8")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
