import CryptoKit
import Darwin
import Foundation
import UniversalControlCore

enum PairingError: Error, LocalizedError {
    case notLoginUser
    case invalidHost
    case invalidKey
    case hiddenInputUnavailable
    case unsafeKeyFile
    case keyFileCreationFailed
    case destinationExists
    case replacementDeclined
    case sharedKey
    case unsafePairing(PeerDirection)
    case unsafeReceiverPlist
    case writeFailed
    case savedWithoutReceiverPlist(PeerDirection)
    case reloadFailed(PeerDirection, String)

    var errorDescription: String? {
        switch self {
        case .notLoginUser:
            "run this command as the Mac login user without sudo"
        case .invalidHost:
            "the peer host is invalid; no changes were made"
        case .hiddenInputUnavailable:
            "could not read a hidden key; use a terminal or --key-file"
        case .invalidKey:
            "the pairing key is invalid; no changes were made"
        case .unsafeKeyFile:
            "the key file is unsafe or unreadable; no changes were made"
        case .keyFileCreationFailed:
            "could not create the key file; the destination may already exist or be unsafe"
        case .destinationExists:
            "the key file already exists; no changes were made"
        case .replacementDeclined:
            "pairing replacement was declined; no changes were made"
        case .sharedKey:
            "the key is already used by the other edge; choose a different key"
        case .unsafePairing(let direction):
            "the existing \(direction.rawValue) pairing is unsafe; no changes were made"
        case .unsafeReceiverPlist:
            "the receiver launch agent plist is unsafe; no changes were made"
        case .writeFailed:
            "could not save the pairing; no changes were made"
        case .savedWithoutReceiverPlist(let direction):
            "saved the \(direction.rawValue) pairing, but the receiver login entry could not be created. Run universal-control install"
        case .reloadFailed(let direction, let reason):
            "saved the \(direction.rawValue) pairing, but the receiver could not reload: \(reason). Run universal-control restart receiver or universal-control install"
        }
    }
}

private enum SecureKeyFile {
    static func generate(at url: URL, home: URL, owner: uid_t) throws {
        guard PathSafety.hasSafeParentChain(for: url, home: home, owner: owner) else {
            throw PairingError.keyFileCreationFailed
        }

        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            if errno == EEXIST { throw PairingError.destinationExists }
            throw PairingError.keyFileCreationFailed
        }

        var keep = false
        defer {
            close(descriptor)
            if !keep { remove(url) }
        }

        guard fchmod(descriptor, 0o600) == 0 else { throw PairingError.keyFileCreationFailed }
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        let text = Data((PairingKey.hexString(bytes) + "\n").utf8)
        try write(text, to: descriptor)
        guard fsync(descriptor) == 0 else { throw PairingError.keyFileCreationFailed }
        keep = true
    }

    static func read(from url: URL, home: URL, owner: uid_t) throws -> Data {
        guard PathSafety.hasSafeParentChain(for: url, home: home, owner: owner) else {
            throw PairingError.unsafeKeyFile
        }

        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw PairingError.unsafeKeyFile }
        defer { close(descriptor) }

        guard let metadata = FileMetadata.descriptor(descriptor),
              metadata.isPrivateRegularFile(owner: owner)
        else {
            throw PairingError.unsafeKeyFile
        }

        let data = try read(descriptor)
        guard let key = PairingKey.parse(data) else { throw PairingError.invalidKey }
        return key
    }

    private static func write(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                guard count > 0 else { throw PairingError.writeFailed }
                offset += count
            }
        }
    }

    private static func read(_ descriptor: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress, bytes.count)
            }
            guard count >= 0 else { throw PairingError.unsafeKeyFile }
            guard count > 0 else { return data }
            data.append(contentsOf: buffer.prefix(Int(count)))
        }
    }

    private static func remove(_ url: URL) {
        url.path.withCString { _ = unlink($0) }
    }
}

enum HiddenInput {
    static func read(prompt: String) -> String? {
        read(
            prompt: prompt,
            getTerminal: {
                var original = termios()
                return tcgetattr(STDIN_FILENO, &original) == 0 ? original : nil
            },
            setTerminal: { settings in
                var settings = settings
                return tcsetattr(STDIN_FILENO, TCSAFLUSH, &settings) == 0
            },
            readInput: { readLine(strippingNewline: true) },
            writeOutput: write
        )
    }

    static func read(
        prompt: String,
        getTerminal: () -> termios?,
        setTerminal: (termios) -> Bool,
        readInput: () -> String?,
        writeOutput: (String) -> Void
    ) -> String? {
        guard let original = getTerminal() else { return nil }
        var hidden = original
        hidden.c_lflag &= ~tcflag_t(ECHO)
        guard setTerminal(hidden) else { return nil }
        writeOutput(prompt)
        defer {
            _ = setTerminal(original)
            writeOutput("\n")
        }
        return readInput()
    }

    static func confirm(prompt: String) -> Bool {
        write(prompt)
        defer { write("\n") }
        guard let answer = readLine(strippingNewline: true) else { return false }
        return answer.lowercased() == "y" || answer.lowercased() == "yes"
    }

    private static func write(_ text: String) {
        FileHandle.standardError.write(Data(text.utf8))
    }
}

struct PairingController {
    typealias KeyReader = (String) -> String?
    typealias Confirmation = (String) -> Bool

    let inventory: LifecycleInventory
    private let keyReader: KeyReader
    private let confirmation: Confirmation
    private let hostname: () -> String

    init(
        inventory: LifecycleInventory,
        keyReader: @escaping KeyReader = HiddenInput.read,
        confirmation: @escaping Confirmation = HiddenInput.confirm,
        hostname: @escaping () -> String = { ProcessInfo.processInfo.hostName }
    ) {
        self.inventory = inventory
        self.keyReader = keyReader
        self.confirmation = confirmation
        self.hostname = hostname
    }

    static func generateKey(
        at url: URL,
        home: URL = RuntimePaths().home,
        owner: uid_t = getuid()
    ) throws -> String {
        try SecureKeyFile.generate(at: url.standardizedFileURL, home: home, owner: owner)
        return "Created a new private pairing key."
    }

    func pair(direction: PeerDirection, host: String, keyFile: URL?) throws -> String {
        try validateUser()
        guard (try? Peer(direction: direction, host: host, key: Data(repeating: 0, count: 32))) != nil else {
            throw PairingError.invalidHost
        }

        let key = try readKey(from: keyFile)
        let peer = try Peer(direction: direction, host: host, key: key)
        let lock = try MutationLock(url: inventory.mutationLockURL)
        return try withExtendedLifetime(lock) {
            try validateReceiverPlist()
            try LifecycleController(inventory: inventory).validateLocked(.receiver)

            try save(peer)

            do {
                _ = try LifecycleController(inventory: inventory).performLocked(.restart, component: .receiver)
            } catch {
                throw PairingError.reloadFailed(direction, error.localizedDescription)
            }

            let opposite = direction.opposite.rawValue
            let localHost = hostname().isEmpty ? "this-Mac" : hostname()
            return "Paired \(direction.rawValue) locally. On the peer Mac, run: universal-control pair \(opposite) \(localHost) --key-file <transferred-key-file>"
        }
    }

    private func save(_ peer: Peer) throws {
        let peers = try loadPeers()
        if let other = peers[peer.direction.opposite], other.key == peer.key {
            throw PairingError.sharedKey
        }
        if peers[peer.direction] != nil {
            guard confirmation("Replace the existing \(peer.direction.rawValue) pairing? [y/N] ") else {
                throw PairingError.replacementDeclined
            }
        }

        let firstPair = peers.isEmpty
        try writeAtomically(peer.serialized, to: inventory.paths.peerURL(for: peer.direction), mode: 0o600)
        if firstPair {
            do {
                try writeReceiverPlistIfNeeded()
            } catch {
                throw PairingError.savedWithoutReceiverPlist(peer.direction)
            }
        }
    }

    private func validateUser() throws {
        guard getuid() == inventory.consoleUID, geteuid() != 0 else {
            throw PairingError.notLoginUser
        }
        guard FileMetadata.isDirectory(at: inventory.paths.runtimeDirectory) else {
            throw LifecycleMutationError.missing("Universal Control")
        }
    }

    private func readKey(from url: URL?) throws -> Data {
        if let url {
            return try SecureKeyFile.read(
                from: url.standardizedFileURL,
                home: inventory.paths.home,
                owner: inventory.consoleUID
            )
        }
        guard let text = keyReader("Pair key (64 hex characters): ") else { throw PairingError.hiddenInputUnavailable }
        guard let data = PairingKey.parse(text) else { throw PairingError.invalidKey }
        return data
    }

    private func loadPeers() throws -> [PeerDirection: Peer] {
        var peers = [PeerDirection: Peer]()
        for direction in PeerDirection.allCases {
            do {
                if let peer = try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID) {
                    peers[direction] = peer
                }
            } catch {
                throw PairingError.unsafePairing(direction)
            }
        }
        return peers
    }

    private func validateReceiverPlist() throws {
        guard PathSafety.hasSafeParentChain(
            for: inventory.paths.centerPlist,
            home: inventory.paths.home,
            owner: inventory.consoleUID
        ) else {
            throw PairingError.unsafeReceiverPlist
        }
        guard let info = FileMetadata.at(inventory.paths.centerPlist) else { return }
        guard info.isPrivateRegularFile(owner: inventory.consoleUID),
              LaunchAgentPlist.matches(
                  inventory.paths.centerPlist,
                  label: RuntimePaths.receiverLabel,
                  arguments: [inventory.paths.centerBinary.path, "listen"]
              )
        else {
            throw PairingError.unsafeReceiverPlist
        }
    }

    private func writeReceiverPlistIfNeeded() throws {
        guard FileMetadata.at(inventory.paths.centerPlist) == nil else { return }
        do {
            try FileManager.default.createDirectory(
                at: inventory.paths.centerPlist.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw PairingError.writeFailed
        }
        let data: Data
        do {
            data = try RuntimePaths.centerPlistData(executable: inventory.paths.centerBinary.path)
        } catch {
            throw PairingError.writeFailed
        }
        try writeAtomically(data, to: inventory.paths.centerPlist, mode: 0o600)
    }

    private func writeAtomically(_ data: Data, to target: URL, mode: mode_t) throws {
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".universal-control-\(UUID().uuidString)")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard descriptor >= 0 else { throw PairingError.writeFailed }

        var moved = false
        defer {
            close(descriptor)
            if !moved { temporary.path.withCString { _ = unlink($0) } }
        }

        guard fchmod(descriptor, mode) == 0 else { throw PairingError.writeFailed }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                guard count > 0 else { throw PairingError.writeFailed }
                offset += count
            }
        }
        guard fsync(descriptor) == 0 else { throw PairingError.writeFailed }
        let result = temporary.path.withCString { source in
            target.path.withCString { destination in rename(source, destination) }
        }
        guard result == 0 else { throw PairingError.writeFailed }
        moved = true
    }

}

private extension PeerDirection {
    var opposite: PeerDirection { self == .west ? .east : .west }
}
