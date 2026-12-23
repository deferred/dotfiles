import CoreGraphics
import Foundation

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
        let output = NSMutableData()
        let diagnostic = NSMutableData()
        let errorReader = DispatchWorkItem {
            let handle = errors.fileHandleForReading
            while let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty {
                diagnostic.append(chunk.prefix(512 - diagnostic.length))
            }
        }
        let reader = DispatchWorkItem {
            if let data = try? pipe.fileHandleForReading.readToEnd() { output.append(data) }
        }
        DispatchQueue.global().async(execute: reader)
        DispatchQueue.global().async(execute: errorReader)
        let deadline = DispatchTime.now() + timeout
        guard finished.wait(timeout: deadline) == .success, reader.wait(timeout: deadline) == .success,
              errorReader.wait(timeout: deadline) == .success else {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            throw Failure("\(command) timed out after \(timeout)s")
        }
        guard process.terminationStatus == 0 else {
            let reason = process.terminationReason == .uncaughtSignal ? "signal" : "exit"
            let detail = String(decoding: diagnostic as Data, as: UTF8.self).split(whereSeparator: \.isNewline).first
            throw Failure("\(command) failed (\(reason) \(process.terminationStatus))\(detail.map { ": " + $0 } ?? "")")
        }
        guard let text = String(data: output as Data, encoding: .utf8) else {
            throw Failure("\(command) returned invalid UTF-8")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct Identity: Codable, Equatable {
    let vendor, model: UInt32
    let serial: String
    let uuid: UUID

    var logID: String {
        "vendor=\(vendor) model=\(model) serial=\(serial) uuid=\(uuid)"
    }

    var valid: Bool {
        vendor > 0 && model > 0 && uuid.uuidString != "00000000-0000-0000-0000-000000000000"
            && !serial.isEmpty && serial.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            && !serial.allSatisfy { $0 == "0" } && !serial.uppercased().allSatisfy { $0 == "F" }
            && !["UNKNOWN", "NONE", "NULL", "NA", "DEFAULT", "SERIALNUMBER", "12345678", "123456789", "0123456789"]
                .contains(serial.uppercased())
    }
}

struct Screen {
    let id: UInt32
    let uuid: UUID
    let builtin, active: Bool

    static func online() throws -> [Screen] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(64, &ids, &count) == .success, count > 0, count < 64 else {
            throw Failure("Cannot verify online displays")
        }
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGDisplayCreateUUIDFromDisplayID") else {
            throw Failure("CoreGraphics UUID lookup unavailable")
        }
        typealias Lookup = @convention(c) (UInt32) -> Unmanaged<CFUUID>?
        let lookup = unsafeBitCast(symbol, to: Lookup.self)
        return try ids.prefix(Int(count)).map { id in
            guard let ref = lookup(id)?.takeRetainedValue(),
                  let uuid = UUID(uuidString: CFUUIDCreateString(nil, ref) as String) else {
                throw Failure("Missing display UUID")
            }
            return Screen(id: id, uuid: uuid, builtin: CGDisplayIsBuiltin(id) != 0, active: CGDisplayIsActive(id) != 0)
        }
    }
}

struct Discovery {
    var run: (String, [String]) throws -> String = { try Tool.run($0, $1) }
    var screens: () throws -> [Screen] = Screen.online

    struct Row {
        var fields: [String: String] = [:]
        var name: String { fields["Product name"] ?? "Display" }
        var serial: String { fields["AN Serial"] ?? "" }
        var uuid: UUID? { fields["System UUID"].flatMap(UUID.init(uuidString:)) }
        var id: UInt32? { fields["Display ID"].flatMap(UInt32.init) }
        func number(_ key: String) -> UInt32? {
            fields[key]?.split(separator: " ").first.flatMap { UInt32($0) }
        }
        func matches(_ target: Identity) -> Bool {
            serial == target.serial && number("Vendor") == target.vendor && number("Model") == target.model
        }
    }

    func list(all: Bool) throws -> [Row] {
        let text = try run("m1ddc", ["display", "list"] + (all ? ["all"] : []) + ["detailed"])
        var rows: [Row] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.contains("]") { rows.append(Row()); continue }
            let pair = line.dropFirst(2).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard line.hasPrefix("- "), pair.count == 2, !rows.isEmpty,
                  rows[rows.count - 1].fields.updateValue(pair[1].trimmingCharacters(in: .whitespaces),
                                                         forKey: String(pair[0])) == nil else {
                throw Failure("Invalid display list")
            }
        }
        return rows
    }

    func mismatch(_ target: Identity, in rows: [Row]) -> String? {
        guard target.valid else { return "missing or invalid serial, vendor, model or UUID" }
        let matches = rows.filter { $0.serial.lowercased() == target.serial.lowercased() }
        guard !matches.isEmpty else { return "no matching serial" }
        guard matches.count == 1 else { return "duplicate serial" }
        return matches[0].matches(target) ? nil : "serial, vendor or model mismatch"
    }

    func unique(_ target: Identity, in rows: [Row]) -> Bool {
        mismatch(target, in: rows) == nil
    }

    func candidates(report: (String) -> Void = { _ in }) throws -> [(target: Identity, name: String)] {
        let direct = try list(all: true)
        let online = try list(all: false)
        let live = try screens()
        for row in direct where !online.contains(where: { $0.serial.lowercased() == row.serial.lowercased() }) {
            report("Skipping \(row.name): no matching desktop.")
        }
        return online.compactMap { row in
            if live.contains(where: { $0.builtin && ($0.id == row.id || $0.uuid == row.uuid) }) { return nil }
            guard let uuid = row.uuid, let id = row.id,
                  online.filter({ $0.uuid == uuid || $0.id == id }).count == 1,
                  live.contains(where: { $0.id == id && $0.uuid == uuid && !$0.builtin }) else {
                report("Skipping \(row.name): no unique desktop match.")
                return nil
            }
            guard let vendor = row.number("Vendor"), let model = row.number("Model") else {
                report("Skipping \(row.name): missing vendor or model.")
                return nil
            }
            let target = Identity(vendor: vendor, model: model, serial: row.serial, uuid: uuid)
            if let reason = mismatch(target, in: online) ?? mismatch(target, in: direct) {
                report("Skipping \(row.name): \(reason).")
                return nil
            }
            return (target, row.name)
        }
    }
}
