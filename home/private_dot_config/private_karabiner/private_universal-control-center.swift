import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import Network

private func configuredPort() -> NWEndpoint.Port {
    let value = ProcessInfo.processInfo.environment["UNIVERSAL_CONTROL_CENTER_PORT"] ?? "49372"
    return NWEndpoint.Port(value) ?? NWEndpoint.Port("49372")!
}

private let port = configuredPort()
private let requestSeconds = 3.0
private let label = "local.universal-control-center"
private let nonceBytes = 16
private let proofBytes = 32
private let requestBytes = 1 + 8 + nonceBytes
private let frameBytes = requestBytes + proofBytes
private let replyBytes = 1 + proofBytes
private let directions = ["west", "east"]
private let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
private let stateDir = executable.deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
private let queue = DispatchQueue.main

private struct Peer {
    let host: String
    let key: SymmetricKey
}

private func peer(_ direction: String) -> Peer? {
    guard directions.contains(direction),
          let text = try? String(contentsOf: stateDir.appendingPathComponent("universal-control-center-\(direction)"), encoding: .utf8),
          let match = text.wholeMatch(of: #/([a-zA-Z0-9.:%-]+)\n([a-fA-F0-9]{64})\n?/#)
    else { return nil }
    var secret = Data()
    var hex = match.2
    while !hex.isEmpty {
        guard let byte = UInt8(hex.prefix(2), radix: 16) else { return nil }
        secret.append(byte)
        hex = hex.dropFirst(2)
    }
    return Peer(host: String(match.1), key: SymmetricKey(data: secret))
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

private func arrive(until deadline: Date? = nil) -> Bool {
    guard notExpired(deadline) else { return false }
#if UNIVERSAL_CONTROL_CENTER_TEST
    // keep the loopback tests off the user's desktop
    let display: CGDirectDisplayID = 42
    func centerPointer() -> Bool { true }
#else
    guard let event = CGEvent(source: nil) else { return false }
    let point = event.location
    var displays = [CGDirectDisplayID](repeating: 0, count: 32)
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success,
          let display = displays.prefix(Int(count)).first(where: { CGDisplayBounds($0).contains(point) })
    else { return false }
    let bounds = CGDisplayBounds(display)
    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    func centerPointer() -> Bool { CGWarpMouseCursorPosition(center) == .success }
#endif
    guard notExpired(deadline), centerPointer() else { return false }

    let focused = focusDisplay(display, until: deadline)
    guard notExpired(deadline), centerPointer() else { return false }
    return focused && notExpired(deadline)
}

private func focusDisplay(_ display: CGDirectDisplayID, until deadline: Date?) -> Bool {
    let timeout = min(2, deadline?.timeIntervalSinceNow ?? 2)
    guard timeout > 0 else { return false }
    let focusDeadline = DispatchTime.now() + timeout
    let focus = Process()
    guard let home = ProcessInfo.processInfo.environment["HOME"] else { return false }
    focus.executableURL = URL(fileURLWithPath: home).appendingPathComponent(".config/karabiner/universal-control-focus-display.sh")
    focus.arguments = [String(display)]
    do {
        try focus.run()
    } catch {
        return false
    }
    while focus.isRunning && DispatchTime.now() < focusDeadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    if !focus.isRunning { return focus.terminationStatus == 0 }
    focus.terminate()
    let cleanupDeadline = DispatchTime.now() + .milliseconds(100)
    while focus.isRunning && DispatchTime.now() < cleanupDeadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    if focus.isRunning { _ = Darwin.kill(focus.processIdentifier, SIGKILL) }
    return false
}

private func listen() throws -> Never {
    let peers = directions.compactMap(peer)
    guard !peers.isEmpty else { fail("no paired peers") }
    let listener = try NWListener(using: .tcp, on: port)
    listener.stateUpdateHandler = { state in
        if case .failed(let error) = state { fail("receiver failed: \(error)") }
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
                connection.cancel()
                return
            }
            let request = data.prefix(requestBytes)
            let message = request + challenge
            guard let action = request.first, action <= 1,
                  let deadline = decodedDeadline(Data(request.dropFirst().prefix(8))),
                  let peer = peers.first(where: {
                      HMAC<SHA256>.isValidAuthenticationCode(
                          data.dropFirst(requestBytes), authenticating: message, using: $0.key)
                  }) else {
                connection.cancel()
                return
            }
            let success = deadline > Date() && (action == 0 || arrive(until: deadline))
            let result = Data([success ? 1 : 0])
            let reply = result + proof(for: message + result, key: peer.key)
            connection.send(content: reply, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
    listener.start(queue: queue)
    withExtendedLifetime(listener) { dispatchMain() }
}

private typealias Receipt = (file: URL, token: String)

private func send(to peer: Peer, action: UInt8, deadline: Date, receipt: Receipt? = nil) -> Never {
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
        let request = Data([action]) + encodedDeadline(deadline) + nonce
        let message = request + challenge
        connection.send(content: request + proof(for: message, key: peer.key),
                        completion: .contentProcessed { error in
            if let error { fail("could not send to \(peer.host): \(error)") }
        })
        connection.receive(minimumIncompleteLength: replyBytes, maximumLength: replyBytes) { reply, _, _, _ in
            guard let reply, reply.count == replyBytes, reply.first == 1,
                  HMAC<SHA256>.isValidAuthenticationCode(reply.dropFirst(), authenticating: message + Data([1]), using: peer.key)
            else { fail("\(peer.host) denied the request or sent an invalid reply") }
            if let receipt {
                guard notExpired(deadline) else { fail("reply from \(peer.host) arrived too late") }
                do {
                    try Data(receipt.token.utf8).write(to: receipt.file, options: .atomic)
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
    FileHandle.standardError.write(Data("universal-control-center: \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    if args == ["listen"] { try listen() }
    if args == ["arrive"] { exit(arrive() ? EXIT_SUCCESS : EXIT_FAILURE) }
    if args.count == 2, args[0] == "validate" {
        guard peer(args[1]) != nil else { fail("invalid peer configuration: \(args[1])") }
        exit(EXIT_SUCCESS)
    }
    if args.count == 2, args[0] == "agent-plist" {
        let plist: [String: Any] = [
            "AssociatedBundleIdentifiers": [label],
            "Label": label,
            "KeepAlive": true,
            "ProgramArguments": [args[1], "listen"],
        ]
        FileHandle.standardOutput.write(try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
    } else if args.count == 6, args[0] == "request", args[1] == "send" || args[1] == "ping",
              let target = peer(args[2]), let expiry = TimeInterval(args[5]) {
        send(to: target, action: args[1] == "ping" ? 0 : 1, deadline: Date(timeIntervalSince1970: expiry),
             receipt: (URL(fileURLWithPath: args[3]), args[4]))
    } else if args.count == 2, args[0] == "send" || args[0] == "ping", let target = peer(args[1]) {
        send(to: target, action: args[0] == "ping" ? 0 : 1, deadline: Date().addingTimeInterval(requestSeconds))
    } else {
        fail("expected listen, arrive, agent-plist PATH, request ACTION DIRECTION RESULT TOKEN DEADLINE, "
             + "or [validate|send|ping] [west|east] with a paired peer")
    }
} catch {
    fail(error.localizedDescription)
}
