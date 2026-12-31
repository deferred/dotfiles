import Foundation
import IOKit
import Synchronization

struct Recovery: DisplayRecord, Equatable {
    static let file = "recovery.json"
    enum State: String, Codable { case pending, disabled }
    enum Purpose: String, Codable { case setup, watch }
    let target: Identity
    let state: State
    let purpose: Purpose
    var valid: Bool { target.valid }
    var description: String { "\(state.rawValue)/\(purpose.rawValue)" }
}

extension Recovery {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        target = try fields.decode(Identity.self, forKey: .target)
        state = try fields.decode(State.self, forKey: .state)
        purpose = decoder.codingPath.isEmpty && !fields.contains(.purpose)
            ? .watch : try fields.decode(Purpose.self, forKey: .purpose)
    }
}

struct Desktop {
    let name: String
    let online: Bool

    var status: String { online ? "Connected" : "Disconnected" }
}

struct DisplayControl {
    final class WriterState: Sendable {
        let failed = Mutex(false)
        // a later manual disconnect cannot renew ownership while the writer waits
        let returned = Mutex<[UUID: Recovery]>([:])
    }
    var writer = WriterState()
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

    private func onlineName(_ target: Identity) throws -> String? {
        try discovery.candidates().first { $0.target == target }?.name
    }

    private func offlineName(_ target: Identity) throws -> String? {
        let rows = try discovery.list(all: true)
        guard discovery.unique(target, in: rows), let row = rows.first(where: { $0.matches(target) }),
              row.uuid == nil || row.uuid == target.uuid else { return nil }
        let online = try discovery.list(all: false)
        guard !online.contains(where: { $0.uuid == target.uuid || $0.serial.lowercased() == target.serial.lowercased() })
        else { return nil }
        guard try !discovery.screens().contains(where: { $0.uuid == target.uuid }) else { return nil }
        return row.name
    }

    func online(_ target: Identity) throws -> Bool { try onlineName(target) != nil }
    func offline(_ target: Identity) throws -> Bool { try offlineName(target) != nil }

    func desktop(_ target: Identity, checkOnline: Bool = true) throws -> Desktop {
        if checkOnline, let name = try onlineName(target) { return Desktop(name: name, online: true) }
        if let name = try offlineName(target) { return Desktop(name: name, online: false) }
        throw Failure("Monitor missing or unverified. Check the cable or run baton setup.")
    }

    func checkDisable(_ target: Identity, previewCleared: Recovery? = nil, current: () -> Bool) throws {
        guard !writer.failed.withLock({ $0 }) else { throw Failure("Recovery write failed. Run baton stop.") }
        guard try !store.recovery().values.contains(where: { $0 != previewCleared && $0.target.conflicts(with: target) }) else {
            throw DisplayError.recoveryPending
        }
        guard try online(target) else { throw DisplayError.unverifiedDisplay }
        try checkPanels(target, current: current)
    }

    private func checkPanels(_ target: Identity, current: () -> Bool) throws {
        let screens = try discovery.screens()
        guard lidOpen() == true else { throw Failure("Cannot confirm an open lid") }
        guard screens.contains(where: { $0.builtin && $0.active }) else { throw Failure("No active built-in display") }
        let matches = screens.filter { $0.uuid == target.uuid }
        guard matches.count == 1, !matches[0].builtin, matches[0].active else {
            throw Failure("External display is not active")
        }
        guard current() else { throw DisplayError.staleReading }
    }

    private func persist(_ records: [UUID: Recovery]) throws {
        do { try store.save(records) }
        catch { writer.failed.withLock { $0 = true }; throw error }
    }

    func disable(_ target: Identity, purpose: Recovery.Purpose = .watch, current: () -> Bool = { true }) throws {
        try checkDisable(target, current: current)
        var records = try store.recovery()
        let pending = Recovery(target: target, state: .pending, purpose: purpose)
        records[target.uuid] = pending
        try persist(records)
        writer.returned.withLock { $0[target.uuid] = nil }
        do {
            guard try online(target), try store.recovery()[target.uuid] == pending else {
                throw Failure("Display or recovery changed")
            }
            try checkPanels(target, current: current)
            _ = try discovery.run("aspace", ["disable", target.uuid.uuidString])
        } catch { try clearIfOnline(target); throw error }
        guard try offline(target) else {
            try clearIfOnline(target)
            throw Failure("Disable unverified. Check baton status.")
        }
        records = try store.recovery()
        guard records[target.uuid] == pending else { throw Failure("Recovery changed") }
        records[target.uuid] = Recovery(target: target, state: .disabled, purpose: purpose)
        try persist(records)
    }

    func verifiedReturn(_ record: Recovery) throws -> Bool {
        let target = record.target
        if writer.returned.withLock({ $0[target.uuid] == record }) { return true }
        guard try online(target) else { return false }
        writer.returned.withLock { $0[target.uuid] = record }
        return true
    }

    @discardableResult
    func clearIfOnline(_ target: Identity) throws -> Bool {
        let snapshot = try store.records(Recovery.self)
        var records = snapshot.entries
        guard let record = records[target.uuid], record.target == target, try verifiedReturn(record) else { return false }
        guard snapshot.errors.isEmpty else { return true }
        records[target.uuid] = nil
        try persist(records)
        writer.returned.withLock { $0[target.uuid] = nil }
        return true
    }

    func restore(_ target: Identity, current: () -> Bool = { true }) throws {
        guard let record = try store.records(Recovery.self).entries[target.uuid], record.target == target else {
            throw Failure("No matching recovery record")
        }
        if try clearIfOnline(target) { return }
        guard record.state == .disabled, try offline(target),
              try store.records(Recovery.self).entries[target.uuid] == record, current() else {
            throw Failure("Cannot verify ownership or connection. Check aspace list before manual recovery.")
        }
        do { _ = try discovery.run("aspace", ["enable", record.target.uuid.uuidString]) }
        catch { if try !clearIfOnline(record.target) { throw error }; return }
        guard try clearIfOnline(record.target) else { throw Failure("Restore unverified. Check baton status.") }
    }

    func restore() throws {
        let snapshot = try store.records(Recovery.self)
        var errors = snapshot.errors
        for record in snapshot.entries.values {
            do {
                try restore(record.target)
                if !snapshot.errors.isEmpty { errors.append("\(record.target.serial): verified online; repair recovery.json") }
            }
            catch { errors.append("\(record.target.serial): \(error)") }
        }
        if !errors.isEmpty { throw Failure(errors.joined(separator: "; ")) }
    }
}
