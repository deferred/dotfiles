import Foundation

final class WriterLock {
    let fd: Int32

    init(_ store: Store, name: String = "controller.lock", wait: Bool = false) throws {
        try store.prepare()
        let fd = open(store.root.appending(path: name).path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure("Cannot open controller lock") }
        guard flock(fd, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Failure("Controller busy. Run baton stop before setup.")
        }
        self.fd = fd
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
