import CryptoKit
import Darwin
import Foundation
import Network
import OSLog
import UniversalControlCore

private func configuredPort() -> NWEndpoint.Port {
    let value = ProcessInfo.processInfo.environment["UNIVERSAL_CONTROL_CENTER_PORT"] ?? "49372"
    return NWEndpoint.Port(value) ?? NWEndpoint.Port("49372")!
}

private let port = configuredPort()
private let requestSeconds = 3.0
private let nonceBytes = 16
private let proofBytes = 32
private let requestBytes = 1 + 8 + nonceBytes
private let frameBytes = requestBytes + proofBytes
private let replyBytes = 1 + proofBytes
private let directions = PeerDirection.allCases
private let paths = RuntimePaths()
private let queue = DispatchQueue.main
private let logger = Logger(subsystem: "local.universal-control", category: "receiver")

private func peer(_ direction: PeerDirection) -> Peer? {
    try? Peer.load(direction: direction, from: paths)
}

private func proof(for message: Data, key: SymmetricKey) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
}

private func encodedDeadline(_ deadline: Date) -> Data {
    var milliseconds = UInt64(deadline.timeIntervalSince1970 * 1000).bigEndian
    return withUnsafeBytes(of: &milliseconds) { Data($0) }
}

private func decodedDeadline(_ data: Data) -> Date? {
    guard data.count == 8 else { return nil }
    var milliseconds: UInt64 = 0
    for byte in data {
        milliseconds = (milliseconds << 8) | UInt64(byte)
    }
    return Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
}

private func notExpired(_ deadline: Date?) -> Bool {
    deadline.map { $0 > Date() } ?? true
}

private func perform(_ action: CenterAction, until deadline: Date) -> CenterResult? {
    guard notExpired(deadline) else { return nil }
    let direction: PeerDirection?
    switch action {
    case .ping: return .completed
    case .send: direction = nil
    case .west: direction = .west
    case .east: direction = .east
    }
    return try? Arrival().arrive(toward: direction, until: deadline)
}

private func listen() throws -> Never {
    logger.notice("receiver starting")
    let peers = directions.compactMap(peer)
    guard !peers.isEmpty else {
        logger.error("receiver has no paired peers")
        fail("no paired peers")
    }
    let listener = try NWListener(using: .tcp, on: port)
    listener.stateUpdateHandler = { state in
        if case .failed(let error) = state {
            logger.error("receiver listener failed")
            fail("receiver failed: \(error)")
        }
    }
    listener.newConnectionHandler = { connection in
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + requestSeconds) { connection.cancel() }
        let challenge = withUnsafeBytes(of: UUID().uuid) { Data($0) }
        connection.send(content: challenge, completion: .contentProcessed { error in
            if error != nil { connection.cancel() }
        })
        connection.receive(minimumIncompleteLength: frameBytes, maximumLength: frameBytes) { data, _, _, _ in
            guard let data, data.count == frameBytes else {
                logger.notice("receiver rejected malformed request")
                connection.cancel()
                return
            }
            let request = data.prefix(requestBytes)
            let message = request + challenge
            guard let action = CenterAction.allCases.first(where: { $0.wireCode == request.first }),
                  let deadline = decodedDeadline(Data(request.dropFirst().prefix(8))),
                   let peer = peers.first(where: {
                       HMAC<SHA256>.isValidAuthenticationCode(
                           data.dropFirst(requestBytes), authenticating: message, using: SymmetricKey(data: $0.key))
                   }) else {
                logger.notice("receiver rejected unauthenticated request")
                connection.cancel()
                return
            }
            logger.notice("receiver accepted authenticated request")
            let result = Data([perform(action, until: deadline)?.rawValue ?? 0])
            let reply = result + proof(for: message + result, key: SymmetricKey(data: peer.key))
            connection.send(content: reply, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
    listener.start(queue: queue)
    logger.notice("receiver listening")
    withExtendedLifetime(listener) { dispatchMain() }
}

private typealias Receipt = (file: URL, token: String)

private func send(to peer: Peer, action: CenterAction, deadline: Date, receipt: Receipt? = nil) -> Never {
    let remaining = deadline.timeIntervalSinceNow
    if remaining <= 0 { fail("request to \(peer.host) expired before it started") }
    let connection = NWConnection(host: NWEndpoint.Host(peer.host), port: port, using: .tcp)
    queue.asyncAfter(deadline: .now() + remaining) { fail("no reply from \(peer.host)") }
    connection.stateUpdateHandler = { state in
        if case .failed(let error) = state { fail("could not reach \(peer.host): \(error)") }
    }
    connection.start(queue: queue)
    connection.receive(minimumIncompleteLength: nonceBytes, maximumLength: nonceBytes) { data, _, _, _ in
        guard let challenge = data, challenge.count == nonceBytes else { fail("no challenge from \(peer.host)") }
        let nonce = withUnsafeBytes(of: UUID().uuid) { Data($0) }
        let request = Data([action.wireCode]) + encodedDeadline(deadline) + nonce
        let message = request + challenge
        connection.send(content: request + proof(for: message, key: SymmetricKey(data: peer.key)),
                        completion: .contentProcessed { error in
            if let error { fail("could not send to \(peer.host): \(error)") }
        })
        connection.receive(minimumIncompleteLength: replyBytes, maximumLength: replyBytes) { reply, _, _, _ in
            guard let reply, reply.count == replyBytes, let code = reply.first,
                  let result = CenterResult(rawValue: code), result == .completed || action.isMove,
                  HMAC<SHA256>.isValidAuthenticationCode(
                      reply.dropFirst(), authenticating: message + Data([code]), using: SymmetricKey(data: peer.key))
            else { fail("\(peer.host) denied the request or sent an invalid reply") }
            if let receipt {
                guard notExpired(deadline) else { fail("reply from \(peer.host) arrived too late") }
                do {
                    try result.receipt(token: receipt.token).write(to: receipt.file, options: .atomic)
                } catch {
                    fail("could not record the result: \(error.localizedDescription)")
                }
            }
            exit(EXIT_SUCCESS)
        }
    }
    dispatchMain()
}

private func fail(_ message: String) -> Never {
    logger.error("receiver operation failed")
    FileHandle.standardError.write(Data("\(RuntimePaths.receiverExecutable): \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    if args == ["listen"] { try listen() }
    if args.count == 2, args[0] == "validate",
       let direction = PeerDirection(rawValue: args[1]), peer(direction) != nil {
        exit(EXIT_SUCCESS)
    }
    if args.count == 6, args[0] == "request", let action = CenterAction(rawValue: args[1]),
               let direction = PeerDirection(rawValue: args[2]), let target = peer(direction),
               let expiry = TimeInterval(args[5]) {
        send(to: target, action: action,
             deadline: Date(timeIntervalSince1970: expiry),
             receipt: (URL(fileURLWithPath: args[3]), args[4]))
    } else {
        fail("expected listen, validate [west|east], or request ACTION DIRECTION RESULT TOKEN DEADLINE")
    }
} catch {
    fail(error.localizedDescription)
}
