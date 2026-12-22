import Darwin
import Foundation
import UniversalControlCore

enum SwapError: Error, LocalizedError {
    case unsafePairing(PeerDirection)
    case renameFailed
    case reloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsafePairing(let direction):
            "the existing \(direction.rawValue) pairing is unsafe; no changes were made"
        case .renameFailed:
            "could not exchange the peer mappings; no changes were made"
        case .reloadFailed(let reason):
            "peer mappings were exchanged, but the receiver could not reload: \(reason). Run universal-control restart receiver or universal-control install"
        }
    }
}

struct SwapController {
    let inventory: LifecycleInventory

    func perform() throws -> String {
        let lock = try MutationLock(url: inventory.mutationLockURL)
        return try withExtendedLifetime(lock) {
            let changed = try swapFiles()
            guard changed else { return "No peer mappings are configured to swap." }

            do {
                _ = try LifecycleController(inventory: inventory).performLocked(.restart, component: .receiver)
            } catch {
                throw SwapError.reloadFailed(error.localizedDescription)
            }
            return "Swapped the local peer mappings. Update the reciprocal edge on each peer Mac."
        }
    }

    private func swapFiles() throws -> Bool {
        let peers = try loadPeers()
        guard !peers.isEmpty else { return false }
        try LifecycleController(inventory: inventory).validateLocked(.receiver)

        let west = inventory.paths.peerURL(for: .west)
        let east = inventory.paths.peerURL(for: .east)
        switch (peers[.west] != nil, peers[.east] != nil) {
        case (true, true):
            guard renameatx_np(AT_FDCWD, west.path, AT_FDCWD, east.path, UInt32(RENAME_SWAP)) == 0 else {
                throw SwapError.renameFailed
            }
        case (true, false):
            try move(west, to: east)
        case (false, true):
            try move(east, to: west)
        case (false, false):
            return false
        }
        return true
    }

    private func loadPeers() throws -> [PeerDirection: Peer] {
        var peers = [PeerDirection: Peer]()
        for direction in PeerDirection.allCases {
            do {
                if let peer = try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID) {
                    peers[direction] = peer
                }
            } catch {
                throw SwapError.unsafePairing(direction)
            }
        }
        return peers
    }

    private func move(_ source: URL, to destination: URL) throws {
        let result = source.path.withCString { sourcePath in
            destination.path.withCString { destinationPath in rename(sourcePath, destinationPath) }
        }
        guard result == 0 else { throw SwapError.renameFailed }
    }
}
