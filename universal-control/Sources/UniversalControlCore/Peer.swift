import Darwin
import Foundation

public enum PeerError: Error, Equatable, LocalizedError {
    case unsafeParent(PeerDirection)
    case symlink(PeerDirection)
    case notRegular(PeerDirection)
    case wrongOwner(PeerDirection)
    case wrongMode(PeerDirection)
    case multipleLinks(PeerDirection)
    case unreadable(PeerDirection)
    case invalidContents(PeerDirection)

    public var errorDescription: String? {
        switch self {
        case .unsafeParent(let direction): "\(direction.rawValue) pairing has an unsafe parent"
        case .symlink(let direction): "\(direction.rawValue) pairing is a symlink"
        case .notRegular(let direction): "\(direction.rawValue) pairing is not a regular file"
        case .wrongOwner(let direction): "\(direction.rawValue) pairing has the wrong owner"
        case .wrongMode(let direction): "\(direction.rawValue) pairing must have mode 0600"
        case .multipleLinks(let direction): "\(direction.rawValue) pairing has multiple links"
        case .unreadable(let direction): "\(direction.rawValue) pairing could not be read"
        case .invalidContents(let direction): "\(direction.rawValue) pairing has invalid contents"
        }
    }
}

public struct Peer: Equatable, Sendable {
    public let direction: PeerDirection
    public let host: String
    public let key: Data

    public init(direction: PeerDirection, host: String, key: Data) throws {
        guard Self.validHost(host), key.count == 32 else {
            throw PeerError.invalidContents(direction)
        }
        self.direction = direction
        self.host = host
        self.key = key
    }

    public var keyHex: String {
        PairingKey.hexString(key)
    }

    public var serialized: Data {
        Data("\(host)\n\(keyHex)\n".utf8)
    }

    public static func isValidHost(_ host: String) -> Bool {
        validHost(host)
    }

    public static func load(
        direction: PeerDirection,
        from paths: RuntimePaths,
        owner: uid_t = getuid()
    ) throws -> Peer? {
        let url = paths.peerURL(for: direction)
        guard PathSafety.hasSafeParentChain(for: url, home: paths.home, owner: owner) else {
            throw PeerError.unsafeParent(direction)
        }

        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            if errno == ELOOP { throw PeerError.symlink(direction) }
            throw PeerError.unreadable(direction)
        }
        defer { close(descriptor) }

        guard let metadata = FileMetadata.descriptor(descriptor) else {
            throw PeerError.unreadable(direction)
        }
        if metadata.isSymbolicLink {
            throw PeerError.symlink(direction)
        }
        guard metadata.isRegular else {
            throw PeerError.notRegular(direction)
        }
        guard metadata.owner == owner else {
            throw PeerError.wrongOwner(direction)
        }
        guard metadata.mode == 0o600 else {
            throw PeerError.wrongMode(direction)
        }
        guard metadata.links == 1 else {
            throw PeerError.multipleLinks(direction)
        }

        let data = try read(descriptor: descriptor, direction: direction)
        guard let text = String(data: data, encoding: .utf8),
              let (host, key) = Self.parse(text),
              let peer = try? Peer(direction: direction, host: host, key: key)
        else {
            throw PeerError.invalidContents(direction)
        }
        return peer
    }

    private static func parse(_ text: String) -> (String, Data)? {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        guard lines.count == 2, validHost(lines[0]), let key = PairingKey.parse(lines[1]) else {
            return nil
        }
        return (lines[0], key)
    }

    private static func read(descriptor: Int32, direction: PeerDirection) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress, bytes.count)
            }
            guard count >= 0 else { throw PeerError.unreadable(direction) }
            guard count > 0 else { return data }
            data.append(contentsOf: buffer.prefix(Int(count)))
        }
    }

    private static func validHost(_ host: String) -> Bool {
        !host.isEmpty && host.utf8.allSatisfy { byte in
            (byte >= 48 && byte <= 57) ||
                (byte >= 65 && byte <= 90) ||
                (byte >= 97 && byte <= 122) ||
                byte == 46 || byte == 58 || byte == 37 || byte == 45
        }
    }

}
