import Foundation
import Security

struct Login: Codable, Equatable {
    let boot: UUID
    let session: UInt32

    static func current() throws -> Login {
        var buffer = [CChar](repeating: 0, count: 64)
        var length = buffer.count
        var id: SecuritySessionId = 0
        var attributes = SessionAttributeBits()
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &length, nil, 0) == 0,
              let boot = UUID(uuidString: buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }),
              SessionGetInfo(SecuritySessionId.max, &id, &attributes) == errSecSuccess,
              attributes.contains(.sessionHasGraphicAccess) else { throw Failure("Cannot verify GUI login") }
        return Login(boot: boot, session: id)
    }
}

extension Store {
    func stopped(login: () throws -> Login = Login.current) throws -> Bool {
        let current = try login()
        let marker: Login? = try load("stopped.json")
        return marker == current
    }

    func clearStop() throws {
        do { try FileManager.default.removeItem(at: root.appending(path: "stopped.json")) }
        catch CocoaError.fileNoSuchFile {}
    }
}

extension DisplayControl {
    func resume(report: (String) -> Void = { print($0) }) throws -> [UUID: MonitorProfile] {
        let recovery = try store.records(Recovery.self)
        var issues = recovery.errors
        var profiles: [UUID: MonitorProfile] = [:]
        do { profiles = try MonitorProfile.load(store).filter { !$0.value.needsSetup } }
        catch { issues.append(String(describing: error)) }
        if !issues.isEmpty { profiles.removeAll() }
        for (uuid, record) in recovery.entries {
            let target = record.target
            let watching = record.state == .disabled && record.purpose == .watch && profiles[uuid]?.target == target
            do {
                if try clearIfOnline(target) {
                    if !recovery.errors.isEmpty { issues.append("\(target.serial): verified online; repair recovery.json") }
                    continue
                }
                guard record.state == .disabled else {
                    throw Failure("Pending change. Verify manually with aspace list.")
                }
                if watching { continue }
                try restore(target)
            } catch {
                if !watching { profiles = profiles.filter { !$0.value.target.conflicts(with: target) } }
                issues.append("\(target.serial): \(error)")
            }
        }
        if !issues.isEmpty && profiles.isEmpty { throw Failure(issues.joined(separator: "; ")) }
        issues.forEach(report)
        return profiles
    }
}

package enum Controller {
    package static func start() throws {
        try start(Store(), launch: startAgent)
    }

    static func start(_ store: Store, login: () throws -> Login = Login.current, launch: () throws -> Void) throws {
        guard try !WriterLock.busy(store, name: "restore.lock") else { throw Failure("Restore in progress") }
        if try WriterLock.busy(store) {
            print("baton is already running or setup is in progress. Check baton status.")
            return
        }
        let session = try login()
        let paused = try withExtendedLifetime(WriterLock(store)) {
            guard try !WriterLock.busy(store, name: "restore.lock") else { throw Failure("Restore in progress") }
            let paused = try store.stopped { session }
            try store.clearStop()
            return paused
        }
        do { try launch() }
        catch {
            if paused {
                try withExtendedLifetime(WriterLock(store)) {
                    try store.save(session, "stopped.json")
                }
            }
            throw Failure("Cannot start the baton LaunchAgent. Check its installation. \(error)")
        }
        print("Requested background switching. Run baton status to check or baton stop to pause.")
    }

    package static func afterSetup() throws {
        let plist = URL.homeDirectory.appending(path: "Library/LaunchAgents/local.baton.plist")
        try afterSetup(Store(), installed: FileManager.default.fileExists(atPath: plist.path), start: startAgent)
    }

    static func afterSetup(_ store: Store, installed: Bool, login: () throws -> Login = Login.current,
                           start: () throws -> Void) throws {
        guard try MonitorProfile.load(store).values.contains(where: { !$0.needsSetup }) else {
            print("No active displays. Run baton setup to add one.")
            return
        }
        guard try !WriterLock.busy(store) else { return }
        guard installed, (try? store.stopped(login: login)) == false,
              try !WriterLock.busy(store, name: "restore.lock") else {
            print("Run baton start to enable automatic switching.")
            return
        }
        try start()
    }

    private static func startAgent() throws {
        try startAgent { try Tool.run($0, $1) }
    }

    static func startAgent(run: (String, [String]) throws -> String) throws {
        // kickstart waits through launchd's restart delay, which can exceed the tool timeout
        _ = try run("/bin/launchctl", ["print", "gui/\(getuid())/local.baton"])
        _ = try run("/bin/launchctl", ["start", "local.baton"])
    }

    package static func status() throws {
        try status(DisplayControl())
    }

    @discardableResult
    static func status(_ control: DisplayControl, preview: Bool = false, login: () throws -> Login = Login.current,
                       report: (String) -> Void = { print($0) }) throws -> [UUID: MonitorProfile] {
        let store = control.store
        let switching = Switching(store, login: login)
        func snapshot<T: DisplayRecord>(_ type: T.Type) -> (entries: [UUID: T], damaged: Bool) {
            do {
                let records = try store.records(type)
                records.errors.forEach(report)
                return (records.entries, !records.errors.isEmpty)
            } catch {
                report(String(describing: error))
                return ([:], true)
            }
        }
        let (profiles, badProfiles) = snapshot(MonitorProfile.self)
        let (recovery, badRecovery) = snapshot(Recovery.self)
        let damaged = badProfiles || badRecovery
        let active = profiles.filter { !$0.value.needsSetup && !damaged }
        if !preview || active.isEmpty { report(switching.summary) }
        var targets = profiles.values.map(\.target)
        for record in recovery.values where !targets.contains(record.target) { targets.append(record.target) }
        if targets.isEmpty && !damaged { report("No saved displays. Run baton setup.") }
        if damaged { report("Switching blocked. Repair damaged records.") }
        for target in targets.sorted(by: { $0.serial < $1.serial }) {
            if preview && active[target.uuid]?.target == target { continue }
            let profile = profiles[target.uuid]?.target == target ? profiles[target.uuid] : nil
            let record = recovery[target.uuid]?.target == target ? recovery[target.uuid] : nil
            report(control.displayStatus(target, profile: profile, recovery: record, switching: switching,
                                         badProfiles: badProfiles, badRecovery: badRecovery))
        }
        return active
    }

    package static func stop() throws {
        try stop(DisplayControl())
    }

    static func stop(_ control: DisplayControl, login: () throws -> Login = Login.current) throws {
        let request = try WriterLock(control.store, name: "restore.lock")
        defer { withExtendedLifetime(request) {} }
        var issues: [String] = []
        do { try control.store.save(login(), "stopped.json") }
        catch { issues.append("Could not save manual stop: \(error)") }
        let lock = try WriterLock(control.store, wait: true)
        do { try withExtendedLifetime(lock) { try control.restore() } }
        catch { issues.append(String(describing: error)) }
        if !issues.isEmpty { throw Failure(issues.joined(separator: "; ")) }
    }
}
