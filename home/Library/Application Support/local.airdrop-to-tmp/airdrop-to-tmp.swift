import CoreServices
import Darwin
import Dispatch
import Foundation

private let quietNanoseconds: UInt64 = 5_000_000_000
private let handledAttribute = "local.airdrop-to-tmp.handled"

private func report(_ message: String) {
    FileHandle.standardError.write(Data("airdrop-to-tmp: \(message)\n".utf8))
}

private func fail(_ message: String) -> Never {
    report(message)
    exit(EXIT_FAILURE)
}

private func systemError(_ code: Int32 = errno) -> String {
    String(cString: strerror(code))
}

private func airDropTimestamp(_ fd: Int32) -> time_t? {
    var bytes = [UInt8](repeating: 0, count: 256)
    let size = bytes.withUnsafeMutableBytes {
        fgetxattr(fd, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0)
    }
    guard size > 0 else { return nil }
    let fields = String(decoding: bytes.prefix(size), as: UTF8.self)
        .split(separator: ";", omittingEmptySubsequences: false)
    guard fields.count >= 3, fields[2] == "sharingd" else { return nil }
    return time_t(fields[1], radix: 16)
}

private func hasNoACL(_ fd: Int32) -> Bool {
    // a mode change cannot hide a file if its ACL grants access
    guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return errno == ENOENT }
    defer { _ = acl_free(UnsafeMutableRawPointer(acl)) }
    var entry: acl_entry_t?
    return acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) == -1 && errno == EINVAL
}

private func isMovableType(_ info: stat) -> Bool {
    switch info.st_mode & mode_t(S_IFMT) {
    case mode_t(S_IFDIR): return true
    case mode_t(S_IFREG): return info.st_nlink == 1
    default: return false
    }
}

private func candidateName(_ name: String, suffix: Int) -> String? {
    guard suffix > 1 else { return name }
    let dot = name.lastIndex(of: ".").flatMap { name.index(after: $0) == name.endIndex ? nil : $0 }
    var stem = String(name[..<(dot ?? name.endIndex)])
    let tail = "-\(suffix)\(name[(dot ?? name.endIndex)...])"
    // shorten whole characters so the suffix fits in the file name limit
    while !stem.isEmpty, stem.utf8.count + tail.utf8.count > NAME_MAX { stem.removeLast() }
    return stem.isEmpty ? nil : stem + tail
}

private func moveExclusively(_ name: String, file: stat, from source: Int32, to target: Int32) -> Int32 {
    for suffix in 1...10_000 {
        guard let candidate = candidateName(name, suffix: suffix) else { return ENAMETOOLONG }
        // narrow the window in which another entry can take this name
        var current = stat()
        guard fstatat(source, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              current.st_dev == file.st_dev, current.st_ino == file.st_ino, isMovableType(current) else { return ESTALE }
        if renameatx_np(source, name, target, candidate, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let error = errno
        if error != EEXIST { return error }
    }
    return EEXIST
}

private struct FileKey: Hashable {
    let device: dev_t
    let inode: ino_t
}

private struct Snapshot: Equatable {
    let size: off_t
    let mtime, mtimeNsec, ctime, ctimeNsec: Int

    init(_ info: stat) {
        size = info.st_size
        (mtime, mtimeNsec) = (info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec)
        (ctime, ctimeNsec) = (info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec)
    }
}

private func entryName(_ entry: UnsafeMutablePointer<dirent>) -> String? {
    withUnsafeBytes(of: &entry.pointee.d_name) {
        String(validatingCString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
    }
}

// an open writer may change a nested file without sending another folder event
private func snapshotChildren(_ fd: Int32, device: dev_t, into entries: inout [ino_t: Snapshot]) -> Bool {
    guard let dir = fdopendir(fd) else { close(fd); return false }
    defer { closedir(dir) }
    while true {
        errno = 0
        guard let entry = readdir(dir) else { return errno == 0 }
        guard let name = entryName(entry) else { return false }
        if name == "." || name == ".." { continue }
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_dev == device else { return false }
        let previous = entries.updateValue(Snapshot(info), forKey: info.st_ino)
        if info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) {
            guard previous == nil else { return false }
            let child = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard child >= 0, snapshotChildren(child, device: device, into: &entries) else { return false }
        }
    }
}

private struct Pending {
    let snapshot: [ino_t: Snapshot]
    let since: UInt64
}

@MainActor
private final class Watcher {
    let downloads: String
    let target: Int32
    let cutoff: time_t
    var pending: [FileKey: Pending] = [:]
    var scanPending = false

    init(downloads: String, target: Int32, cutoff: time_t) {
        self.downloads = downloads
        self.target = target
        self.cutoff = cutoff
    }

    func run() -> Never {
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagIgnoreSelf
        guard let stream = FSEventStreamCreate(nil, { _, info, count, _, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated {
                if UnsafeBufferPointer(start: flags, count: count).contains(where: {
                    $0 & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0
                }) {
                    fail("Downloads moved or was replaced; exiting so launchd restarts the agent")
                }
                watcher.scheduleScan()
            }
        }, &context, [downloads] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
           0.25, FSEventStreamCreateFlags(flags)) else {
            fail("cannot create Downloads event stream")
        }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else { fail("cannot start Downloads event stream") }
        // pick up transfers that arrived while the agent was not running
        DispatchQueue.main.async { self.scan() }
        withExtendedLifetime(self) { dispatchMain() }
    }

    private func scheduleScan() {
        guard !scanPending else { return }
        scanPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { self.scan() }
    }

    private func scan() {
        scanPending = false
        let source = open(downloads, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard source >= 0 else { return report("cannot open \(downloads): \(systemError())") }
        guard let dir = fdopendir(source) else {
            let error = errno
            close(source)
            return report("cannot read \(downloads): \(systemError(error))")
        }
        defer { closedir(dir) }

        // collect names before moving files so removals cannot disrupt directory iteration
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(dir) else {
                if errno != 0 { report("cannot read \(downloads): \(systemError())") }
                break
            }
            let type = Int32(entry.pointee.d_type)
            guard type == DT_REG || type == DT_DIR || type == DT_UNKNOWN else { continue }
            if let name = entryName(entry), !name.hasPrefix("."),
               !["download", "crdownload", "part"].contains(name.pathExtension.lowercased()) {
                names.append(name)
            }
        }

        var seen = Set<FileKey>()
        for name in names { process(name, source: source, seen: &seen) }
        pending = pending.filter { seen.contains($0.key) }
        // timers run only while a transfer is still settling
        if !pending.isEmpty { scheduleScan() }
    }

    private func process(_ name: String, source: Int32, seen: inout Set<FileKey>) {
        var info = stat()
        guard fstatat(source, name, &info, AT_SYMLINK_NOFOLLOW) == 0, isMovableType(info) else { return }
        let fd = openat(source, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }

        guard fstat(fd, &info) == 0, isMovableType(info), info.st_uid == geteuid(),
              let timestamp = airDropTimestamp(fd), timestamp >= cutoff,
              fgetxattr(fd, handledAttribute, nil, 0, 0, 0) == -1, errno == ENOATTR else { return }

        // an arrival event can precede the last write, so wait until the transfer settles
        let key = FileKey(device: info.st_dev, inode: info.st_ino)
        var snapshot = [info.st_ino: Snapshot(info)]
        if info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) {
            let directory = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard directory >= 0, snapshotChildren(directory, device: info.st_dev, into: &snapshot) else {
                return report("leaving \(name) in Downloads: cannot check all folder entries")
            }
        }
        let now = DispatchTime.now().uptimeNanoseconds
        seen.insert(key)
        guard let previous = pending[key], previous.snapshot == snapshot else {
            pending[key] = Pending(snapshot: snapshot, since: now)
            return
        }
        guard now - previous.since >= quietNanoseconds else { return }
        pending[key] = nil

        guard hasNoACL(fd) else {
            report("leaving \(name) in Downloads: cannot verify that its ACL is private")
            return
        }
        let original = info.st_mode & 0o7777
        let privateMode = original & mode_t(S_IRWXU)
        if privateMode != original, fchmod(fd, privateMode) != 0 {
            report("cannot make \(name) private: \(systemError())")
            return
        }
        let result = moveExclusively(name, file: info, from: source, to: target)
        if result == 0 {
            // keep quarantine intact when the user puts the file back in Downloads
            if fsetxattr(fd, handledAttribute, "1", 1, 0, 0) != 0 {
                report("moved \(name) but could not mark it as handled: \(systemError())")
            }
            return
        }
        if privateMode != original, fchmod(fd, original) != 0 {
            report("cannot restore permissions on \(name): \(systemError())")
        }
        guard result != ESTALE else { return }
        report("cannot move \(name); leaving it in Downloads: \(systemError(result))")
    }
}

private extension String {
    var pathExtension: String { (self as NSString).pathExtension }
}

let args = CommandLine.arguments
guard args.count == 4 else { fail("usage: \(args[0]) DOWNLOADS DESTINATION FIRST_RUN_FILE") }
let source = open(args[1], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
let accessHint = "check Downloads access in Privacy & Security"
guard source >= 0 else { fail("cannot open \(args[1]): \(systemError()); \(accessHint)") }
guard let dir = fdopendir(source) else { fail("cannot read \(args[1]): \(systemError()); \(accessHint)") }
errno = 0
if readdir(dir) == nil, errno != 0 { fail("cannot read \(args[1]): \(systemError()); \(accessHint)") }
closedir(dir)

guard let resolved = realpath(args[1], nil) else { fail("cannot resolve \(args[1]): \(systemError())") }
let downloads = String(cString: resolved)
free(resolved)
let target = open(args[2], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
guard target >= 0 else { fail("cannot open destination \(args[2]): \(systemError())") }

// the creation time skips older downloads and stays the same across restarts
let firstRun = open(args[3], O_RDONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
var firstRunInfo = stat()
guard firstRun >= 0, fstat(firstRun, &firstRunInfo) == 0 else { fail("cannot read first-run date: \(systemError())") }
close(firstRun)
Watcher(downloads: downloads, target: target, cutoff: firstRunInfo.st_birthtimespec.tv_sec).run()
