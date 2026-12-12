import CoreGraphics
import CryptoKit
import Foundation
import Network

private let port: NWEndpoint.Port = 49372
private let requestSeconds = 3.0
private let focusTimeout: DispatchTimeInterval = .seconds(2)
private let label = "local.uc-center"
private let bundleIdentifier = "local.uc-center"
private let directions = ["west", "east"]
private let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
private let config = executable.deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
private let queue = DispatchQueue.main

private struct Peer {
    let host: String
    let key: SymmetricKey
}

private func peer(_ direction: String) -> Peer? {
    guard directions.contains(direction),
          let text = try? String(contentsOf: config.appendingPathComponent("uc-center-\(direction)"), encoding: .utf8)
    else { return nil }
    let fields = text.split(whereSeparator: \.isWhitespace)
    guard fields.count == 2, fields[1].utf8.count == 64 else { return nil }
    var secret = Data()
    var hex = fields[1]
    while !hex.isEmpty {
        guard let byte = UInt8(hex.prefix(2), radix: 16) else { return nil }
        secret.append(byte)
        hex = hex.dropFirst(2)
    }
    return Peer(host: String(fields[0]), key: SymmetricKey(data: secret))
}

private func proof(for challenge: Data, action: UInt8, key: SymmetricKey) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: Data([action]) + challenge, using: key))
}

private func arrive() -> Bool {
    guard let event = CGEvent(source: nil) else { return false }
    let point = event.location
    var displays = [CGDirectDisplayID](repeating: 0, count: 32)
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success,
          let display = displays.prefix(Int(count)).first(where: { CGDisplayBounds($0).contains(point) })
    else { return false }
    let bounds = CGDisplayBounds(display)
    guard CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY)) == .success else { return false }

    let focus = Process()
    focus.executableURL = config.appendingPathComponent("uc-focus-display.sh")
    focus.arguments = [String(display)]
    do {
        try focus.run()
    } catch {
        return false
    }
    let deadline = DispatchTime.now() + focusTimeout
    while focus.isRunning && DispatchTime.now() < deadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    if focus.isRunning {
        focus.terminate()
        focus.waitUntilExit()
        return false
    }
    return focus.terminationStatus == 0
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
        connection.receive(minimumIncompleteLength: 33, maximumLength: 33) { data, _, _, _ in
            guard let data, data.count == 33, let action = data.first, action <= 1,
                  peers.contains(where: {
                      HMAC<SHA256>.isValidAuthenticationCode(
                          Data(data.dropFirst()), authenticating: Data([action]) + challenge, using: $0.key)
                  }) else {
                connection.cancel()
                return
            }
            let success = action == 0 || arrive()
            connection.send(content: Data([success ? 1 : 0]), completion: .contentProcessed { _ in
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
    connection.receive(minimumIncompleteLength: 16, maximumLength: 16) { data, _, _, _ in
        guard let challenge = data, challenge.count == 16 else { fail("no challenge from \(peer.host)") }
        connection.send(content: Data([action]) + proof(for: challenge, action: action, key: peer.key),
                        completion: .contentProcessed { error in
            if let error { fail("could not send to \(peer.host): \(error)") }
        })
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { reply, _, _, _ in
            guard reply == Data([1]) else { fail("\(peer.host) denied the request or could not locate the pointer") }
            if let receipt {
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
    FileHandle.standardError.write(Data("uc-center: \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    if args == ["listen"] { try listen() }
    if args == ["arrive"] { exit(arrive() ? EXIT_SUCCESS : EXIT_FAILURE) }
    if args.count == 2, args[0] == "agent-plist" {
        let plist: [String: Any] = [
            "AssociatedBundleIdentifiers": [bundleIdentifier],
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
             + "or [send|ping] [west|east] with a paired peer")
    }
} catch {
    fail(error.localizedDescription)
}
