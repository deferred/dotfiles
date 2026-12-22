import Foundation

final class WriterLock {
    let fd: Int32

    init(_ store: Store, name: String = "controller.lock", wait: Bool = false) throws {
        try store.prepare()
        fd = open(store.root.appending(path: name).path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure("Cannot open controller lock") }
        guard flock(fd, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Failure("Controller busy. Run baton restore before setup.")
        }
    }

    deinit { close(fd) }

    static func busy(_ store: Store, name: String = "controller.lock") throws -> Bool {
        let fd = open(store.root.appending(path: name).path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        if fd < 0 && errno == ENOENT { return false }
        guard fd >= 0 else { throw Failure("Cannot inspect controller lock") }
        defer { close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 { return false }
        guard errno == EWOULDBLOCK else { throw Failure("Cannot inspect controller lock") }
        return true
    }
}

extension DisplayControl {
    func resume() throws -> MonitorProfile? {
        var record = try store.recovery()
        if let target = record?.target, try clearIfOnline(target) { record = nil }
        if record?.state == .pending { throw Failure("Pending change. Verify the desktop manually with aspace list.") }
        let profile: MonitorProfile?
        do { profile = try MonitorProfile.load(store) }
        catch { try restore(); throw error }
        if let record, record.target != profile?.target { try restore() }
        return profile
    }
}

package enum Controller {
    package static func startAgent() throws {
        try startAgent { try Tool.run($0, $1) }
    }

    static func startAgent(run: (String, [String]) throws -> String) throws {
        _ = try run("/bin/launchctl", ["kickstart", "gui/\(getuid())/local.baton"])
    }

    package static func status() throws {
        let store = Store()
        print("Controller: \(try WriterLock.busy(store) ? "running" : "stopped")")
        print("Recovery: \(try store.recovery()?.state.rawValue ?? "none")")
        print("Setup: \(try MonitorProfile.load(store) == nil ? "needed" : "complete")")
    }

    package static func restore() throws {
        let control = DisplayControl()
        let request = try WriterLock(control.store, name: "restore.lock")
        defer { withExtendedLifetime(request) {} }
        let lock = try WriterLock(control.store, wait: true)
        try withExtendedLifetime(lock) { try control.restore() }
    }
}
