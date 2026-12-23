import Foundation
import IOKit

struct Store {
    var root = URL.applicationSupportDirectory.appending(path: "local.baton")

    func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    }

    func load<T: Decodable>(_ name: String) throws -> T? {
        do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appending(path: name))) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func save<T: Encodable>(_ value: T, _ name: String) throws {
        try prepare()
        let temp = root.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try JSONEncoder().encode(value).write(to: temp, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        guard rename(temp.path, root.appending(path: name).path) == 0 else { throw Failure("Cannot replace \(name)") }
    }

    func recovery() throws -> Recovery? {
        let record: Recovery? = try load("recovery.json")
        guard record?.target.valid != false else { throw Failure("Invalid recovery identity") }
        return record
    }
}

struct Recovery: Codable {
    enum State: String, Codable { case pending, disabled }
    let target: Identity
    let state: State
}

struct DisplayControl {
    var discovery = Discovery()
    var store = Store()
    var lidOpen: () -> Bool? = {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        guard let closed = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, nil, 0)?
            .takeRetainedValue() as? Bool else { return nil }
        return !closed
    }

    func online(_ target: Identity) throws -> Bool {
        try discovery.candidates().contains { $0.target == target }
    }

    func offline(_ target: Identity) throws -> Bool {
        let rows = try discovery.list(all: true)
        guard discovery.unique(target, in: rows) else { return false }
        let online = try discovery.list(all: false)
        guard !online.contains(where: { $0.uuid == target.uuid || $0.serial.lowercased() == target.serial.lowercased() })
        else { return false }
        return try !discovery.screens().contains { $0.uuid == target.uuid }
    }

    func checkDisable(_ target: Identity, current: () -> Bool) throws {
        guard try store.recovery() == nil else { throw Failure("Recovery already pending") }
        guard try online(target) else { throw Failure("Cannot verify display. Run baton setup.") }
        try checkPanels(target, current: current)
    }

    private func checkPanels(_ target: Identity, current: () -> Bool) throws {
        let screens = try discovery.screens()
        guard lidOpen() == true else { throw Failure("Cannot confirm an open lid") }
        guard screens.contains(where: { $0.builtin && $0.active }) else { throw Failure("No active built-in display") }
        guard screens.contains(where: { $0.uuid == target.uuid && !$0.builtin && $0.active }) else {
            throw Failure("External display is not active")
        }
        guard current() else { throw Failure("Stale input reading") }
    }

    func disable(_ target: Identity, current: () -> Bool = { true }) throws {
        try checkDisable(target, current: current)
        try store.save(Recovery(target: target, state: .pending), "recovery.json")
        do {
            try checkPanels(target, current: current)
            _ = try discovery.run("aspace", ["disable", target.uuid.uuidString])
        } catch { try clearIfOnline(target); throw error }
        guard try offline(target) else {
            try clearIfOnline(target)
            throw Failure("Disable unverified. Check baton status.")
        }
        try store.save(Recovery(target: target, state: .disabled), "recovery.json")
    }

    @discardableResult
    func clearIfOnline(_ target: Identity) throws -> Bool {
        guard try online(target) else { return false }
        try FileManager.default.removeItem(at: store.root.appending(path: "recovery.json"))
        return true
    }

    func restore(current: () -> Bool = { true }) throws {
        guard let record = try store.recovery(), try !clearIfOnline(record.target) else { return }
        guard record.state == .disabled, try offline(record.target), current() else {
            throw Failure("Cannot verify ownership or connection. Check aspace list before manual recovery.")
        }
        do { _ = try discovery.run("aspace", ["enable", record.target.uuid.uuidString]) }
        catch { if try !clearIfOnline(record.target) { throw error }; return }
        guard try clearIfOnline(record.target) else { throw Failure("Restore unverified. Check baton status.") }
    }
}
