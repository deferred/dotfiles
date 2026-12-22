import Darwin
import Foundation
import UniversalControlCore

enum MoveError: Error, LocalizedError {
    case invalidDisplayLookup
    case yabaiFailed(String)
    case pointerStateUnavailable
    case handoffClientUnavailable
    case unsafePeer(PeerDirection)
    case peerRejected(PeerDirection)
    case handoffFailed(String)
    case partial(arrival: Error?, keyboard: String?)

    var errorDescription: String? {
        switch self {
        case .invalidDisplayLookup:
            return "invalid display lookup result"
        case .yabaiFailed(let message):
            return message
        case .pointerStateUnavailable:
            return "could not read pointer state"
        case .handoffClientUnavailable:
            return "install the handoff client to cross a paired edge"
        case .unsafePeer(let direction):
            return "the \(direction.rawValue) pairing is unsafe; no changes were made"
        case .peerRejected(let direction):
            return "the \(direction.rawValue) peer rejected the handoff"
        case .handoffFailed(let operation):
            return "handoff operation failed: \(operation)"
        case .partial(let arrival, let keyboard):
            var messages = [String]()
            if let arrival {
                messages.append("pointer crossed but destination arrival failed: \(arrival.localizedDescription)")
            }
            if keyboard != nil {
                messages.append("pointer crossed but keyboard transfer failed; click the destination manually")
            }
            return messages.joined(separator: ". ") + "."
        }
    }
}

struct MoveController {
    typealias ArrivalHandler = (_ deadline: Date?) throws -> Void
    typealias CenterRequest = (_ action: CenterAction, _ peer: Peer, _ deadline: Date) throws -> CenterResult

    private struct Display: Decodable {
        let id: Double
    }

    private enum PointerDomain {
        case local
        case remote
    }

    let inventory: LifecycleInventory
    private let arrival: ArrivalHandler
    private let centerRequest: CenterRequest

    init(
        inventory: LifecycleInventory,
        arrival: @escaping ArrivalHandler = { deadline in try Arrival().arrive(until: deadline) },
        centerRequest: CenterRequest? = nil
    ) {
        self.inventory = inventory
        self.arrival = arrival
        self.centerRequest = centerRequest ?? { action, peer, deadline in
            try CenterLauncher(paths: inventory.paths).request(action, peer: peer, deadline: deadline)
        }
    }

    func perform(direction: PeerDirection) throws -> String {
        let lock = try MutationLock(url: lockURL(), timeout: 5)
        return try withExtendedLifetime(lock) {
            switch try pointerDomain() {
            case .local:
                return try moveFromLocal(direction)
            case .remote:
                return try moveFromRemote(direction)
            }
        }
    }

    private func moveFromLocal(_ direction: PeerDirection) throws -> String {
        let neighbor = inventory.commands.run(
            inventory.commands.yabai,
            ["-m", "query", "--displays", "--display", direction.rawValue]
        )
        if neighbor.succeeded {
            _ = try displayID(neighbor)
            let focus = inventory.commands.run(
                inventory.commands.yabai,
                ["-m", "display", "--focus", direction.rawValue]
            )
            guard focus.succeeded else {
                throw MoveError.yabaiFailed(commandMessage(focus, fallback: "could not focus the local display"))
            }
            return ""
        }

        let message = commandMessage(neighbor, fallback: "could not query the local displays")
        guard message == "could not locate a \(direction.rawValue)ward display." else {
            throw MoveError.yabaiFailed(message)
        }

        guard let peer = try loadPeer(direction) else { return "" }
        guard FileMetadata.isExecutable(at: inventory.paths.handoffClient) else {
            throw MoveError.handoffClientUnavailable
        }

        let validation = inventory.commands.run(inventory.paths.centerBinary.path, ["validate", direction.rawValue])
        guard validation.succeeded else { throw MoveError.peerRejected(direction) }

        let ready = client(["ready"])
        guard ready.succeeded else { throw MoveError.handoffFailed("the handoff service is not ready") }

        let currentDisplay = try displayID(inventory.commands.run(
            inventory.commands.yabai,
            ["-m", "query", "--displays", "--display"]
        ))
        let staged = client(["stage-\(direction.rawValue)", String(currentDisplay)])
        guard staged.succeeded else { throw MoveError.handoffFailed("could not stage the current display") }

        let crossed = client([direction.rawValue])
        guard crossed.succeeded else { throw MoveError.handoffFailed("could not cross the paired edge") }

        let deadline = Date().addingTimeInterval(5)
        return try finishCrossing(
            arrival: { _ = try centerRequest(.send, peer, deadline) },
            keyboard: "focus-remote"
        )
    }

    private func moveFromRemote(_ direction: PeerDirection) throws -> String {
        let peers = try PeerDirection.allCases.compactMap(loadPeer)
        if peers.count == 1, let peer = peers.first {
            let action: CenterAction = direction == .west ? .west : .east
            let keyboard = client(["focus-remote"])
            guard keyboard.succeeded else { throw MoveError.handoffFailed("could not focus the remote keyboard") }
            switch try centerRequest(action, peer, Date().addingTimeInterval(5)) {
            case .completed:
                return keyboard.output
            case .edge:
                guard direction == peer.direction.opposite else { return "" }
            }
        }

        let returned = client(["return-\(direction.rawValue)"])
        if returned.status == 2, peers.count != 1 { return "" }
        guard returned.succeeded else { throw MoveError.handoffFailed("could not return toward the local domain") }

        let deadline = Date().addingTimeInterval(5)
        return try finishCrossing(
            arrival: { try arrival(deadline) },
            keyboard: "focus-local"
        )
    }

    private func finishCrossing(arrival: () throws -> Void, keyboard: String) throws -> String {
        let keyboardResult = client([keyboard])
        var arrivalError: Error?
        do {
            try arrival()
        } catch {
            arrivalError = error
        }

        let keyboardError = keyboardResult.succeeded
            ? nil
            : commandMessage(keyboardResult, fallback: "handoff command failed")
        guard arrivalError == nil, keyboardError == nil else {
            throw MoveError.partial(arrival: arrivalError, keyboard: keyboardError)
        }
        return keyboardResult.output
    }

    private func pointerDomain() throws -> PointerDomain {
        guard FileMetadata.exists(at: inventory.paths.handoffClient) else { return .local }
        guard FileMetadata.isExecutable(at: inventory.paths.handoffClient) else {
            throw MoveError.pointerStateUnavailable
        }
        let result = client(["status"])
        guard result.succeeded else { throw MoveError.pointerStateUnavailable }
        switch result.output.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "local": return .local
        case "remote": return .remote
        default: throw MoveError.pointerStateUnavailable
        }
    }

    private func loadPeer(_ direction: PeerDirection) throws -> Peer? {
        do {
            return try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID)
        } catch {
            throw MoveError.unsafePeer(direction)
        }
    }

    private func displayID(_ result: CommandResult) throws -> UInt32 {
        guard result.succeeded else {
            throw MoveError.yabaiFailed(commandMessage(result, fallback: "could not query the local displays"))
        }
        guard let display = try? JSONDecoder().decode(Display.self, from: Data(result.output.utf8)),
              display.id.isFinite,
              display.id > 0,
              display.id.rounded() == display.id,
              display.id <= Double(UInt32.max)
        else {
            throw MoveError.invalidDisplayLookup
        }
        return UInt32(display.id)
    }

    private func client(_ arguments: [String]) -> CommandResult {
        inventory.commands.run(inventory.paths.handoffClient.path, arguments)
    }

    private func commandMessage(_ result: CommandResult, fallback: String) -> String {
        let message = [result.error, result.output]
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return message?.isEmpty == false ? message! : fallback
    }

    private func lockURL() -> URL {
        inventory.mutationLockURL
    }
}
