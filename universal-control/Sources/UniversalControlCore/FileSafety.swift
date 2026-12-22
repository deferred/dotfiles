import Darwin
import Foundation

public struct FileMetadata: Equatable, Sendable {
    public let mode: mode_t
    public let owner: uid_t
    public let links: nlink_t
    public let type: mode_t

    init(_ metadata: stat) {
        mode = metadata.st_mode & 0o7777
        owner = metadata.st_uid
        links = metadata.st_nlink
        type = metadata.st_mode & S_IFMT
    }

    public static func at(_ url: URL) -> FileMetadata? {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0 else { return nil }
        return FileMetadata(metadata)
    }

    public static func descriptor(_ descriptor: Int32) -> FileMetadata? {
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else { return nil }
        return FileMetadata(metadata)
    }

    public var isRegular: Bool {
        type == S_IFREG
    }

    public var isDirectory: Bool {
        type == S_IFDIR
    }

    public var isSymbolicLink: Bool {
        type == S_IFLNK
    }

    public var isSocket: Bool {
        type == S_IFSOCK
    }

    public var isExecutable: Bool {
        isRegular && (mode & 0o111) != 0
    }

    public func isSafeManagedFile(owner: uid_t, executable: Bool = false) -> Bool {
        isRegular && self.owner == owner && links == 1 && mode & 0o022 == 0 && (!executable || isExecutable)
    }

    public func isPrivateRegularFile(owner: uid_t) -> Bool {
        isRegular && self.owner == owner && mode == 0o600 && links == 1
    }

    public static func exists(at url: URL) -> Bool {
        at(url) != nil
    }

    public static func isRegular(at url: URL) -> Bool {
        at(url)?.isRegular == true
    }

    public static func isDirectory(at url: URL) -> Bool {
        at(url)?.isDirectory == true
    }

    public static func isExecutable(at url: URL) -> Bool {
        at(url)?.isExecutable == true
    }
}

public enum PathSafety {
    public static func hasSafeParentChain(for url: URL, home: URL, owner: uid_t) -> Bool {
        let rawPath = url.path
        guard rawPath.hasPrefix("/"),
              !rawPath.contains("/../"),
              !rawPath.hasSuffix("/..")
        else { return false }

        let homePath = home.standardizedFileURL.path
        var current = url.deletingLastPathComponent().standardizedFileURL
        while current.path != "/" {
            var raw = stat()
            if lstat(current.path, &raw) == 0 {
                let metadata = FileMetadata(raw)
                if metadata.isSymbolicLink {
                    guard ["/var", "/etc", "/tmp"].contains(current.path),
                          let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path),
                          destination == "/private\(current.path)" || destination == "private\(current.path)"
                    else { return false }
                } else if !metadata.isDirectory {
                    return false
                }
                if current.path == homePath || current.path.hasPrefix(homePath + "/") {
                    guard metadata.owner == owner else { return false }
                }
            } else if errno != ENOENT {
                return false
            }
            current.deleteLastPathComponent()
        }
        return true
    }
}
