import CryptoKit
import Darwin
import Foundation
import Testing
@testable import UniversalControl
@testable import UniversalControlCore

private enum CenterTestError: Error {
    case binaryNotFound
    case portUnavailable
    case processTimedOut
    case socketClosed
}

private struct CenterProcessResult {
    let status: Int32
    let error: String
}

private func ipv4Address(port: UInt16) -> sockaddr_in {
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    return address
}

private func reservePort() throws -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw CenterTestError.portUnavailable }
    defer { close(descriptor) }

    var address = ipv4Address(port: 0)
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard bound == 0 else { throw CenterTestError.portUnavailable }

    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let result = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            getsockname(descriptor, $0, &length)
        }
    }
    guard result == 0 else { throw CenterTestError.portUnavailable }
    return UInt16(bigEndian: address.sin_port)
}

private func connect(to port: UInt16) throws -> Int32 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw CenterTestError.portUnavailable }
    var address = ipv4Address(port: port)
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard result == 0 else {
        close(descriptor)
        throw CenterTestError.portUnavailable
    }
    return descriptor
}

private func readExactly(_ descriptor: Int32, count: Int) throws -> Data {
    var result = Data()
    while result.count < count {
        var buffer = [UInt8](repeating: 0, count: count - result.count)
        let received = buffer.withUnsafeMutableBytes { bytes in
            recv(descriptor, bytes.baseAddress, bytes.count, 0)
        }
        guard received > 0 else { throw CenterTestError.socketClosed }
        result.append(contentsOf: buffer.prefix(received))
    }
    return result
}

private func sendAll(_ data: Data, on descriptor: Int32) throws {
    var offset = 0
    try data.withUnsafeBytes { bytes in
        while offset < data.count {
            guard let baseAddress = bytes.baseAddress else { throw CenterTestError.socketClosed }
            let sent = send(descriptor, baseAddress.advanced(by: offset), data.count - offset, 0)
            guard sent > 0 else { throw CenterTestError.socketClosed }
            offset += sent
        }
    }
}

private func proof(for message: Data, key: Data) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
}

private final class CenterFixture {
    let root: URL
    let receiverHome: URL
    let senderHome: URL
    let key: Data
    let port: UInt16
    let centerBinary: URL
    let yabaiLog: URL
    private var receiver: Process?

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("universal-control-receiver-\(UUID().uuidString)")
        receiverHome = root.appendingPathComponent("receiver")
        senderHome = root.appendingPathComponent("sender")
        key = Data(repeating: 0x11, count: 32)
        port = try reservePort()
        centerBinary = try Self.findCenterBinary()
        yabaiLog = root.appendingPathComponent("yabai.log")

        try FileManager.default.createDirectory(at: receiverHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: senderHome, withIntermediateDirectories: true)
        try writePeer(home: receiverHome, direction: .east, key: key)
        try writePeer(home: senderHome, direction: .west, key: key)
    }

    deinit {
        stopReceiver()
        try? FileManager.default.removeItem(at: root)
    }

    func writeReceiverKey(_ key: Data, direction: PeerDirection = .east) throws {
        try writePeer(home: receiverHome, direction: direction, key: key)
    }

    func writeSenderKey(_ key: Data, direction: PeerDirection = .west) throws {
        try writePeer(home: senderHome, direction: direction, key: key)
    }

    func startReceiver(yabai: URL? = nil) throws {
        let process = Process()
        process.executableURL = centerBinary
        process.arguments = ["listen"]
        process.environment = environment(home: receiverHome, yabai: yabai)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        receiver = process

        for _ in 0..<100 {
            if !process.isRunning { throw CenterTestError.portUnavailable }
            if let descriptor = try? connect(to: port) {
                close(descriptor)
                return
            }
            usleep(10_000)
        }
        stopReceiver()
        throw CenterTestError.portUnavailable
    }

    func stopReceiver() {
        guard let receiver else { return }
        if receiver.isRunning {
            receiver.terminate()
            for _ in 0..<100 where receiver.isRunning { usleep(10_000) }
            if receiver.isRunning { kill(receiver.processIdentifier, SIGKILL) }
            receiver.waitUntilExit()
        }
        self.receiver = nil
    }

    func runSender(
        _ arguments: [String],
        home: URL? = nil,
        port: UInt16? = nil,
        yabai: URL? = nil,
        timeout: TimeInterval = 5
    ) throws -> CenterProcessResult {
        let process = Process()
        process.executableURL = centerBinary
        process.arguments = arguments
        process.environment = environment(home: home ?? senderHome, port: port ?? self.port, yabai: yabai)
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        try process.run()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(10_000) }
        guard !process.isRunning else {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            throw CenterTestError.processTimedOut
        }
        process.waitUntilExit()
        return CenterProcessResult(
            status: process.terminationStatus,
            error: String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        )
    }

    func runRequest(
        _ action: String,
        direction: PeerDirection = .west,
        home: URL? = nil,
        port: UInt16? = nil,
        yabai: URL? = nil,
        timeout: TimeInterval = 5
    ) throws -> CenterProcessResult {
        let receipt = root.appendingPathComponent("receipt-\(UUID().uuidString)")
        let token = UUID().uuidString
        defer { try? FileManager.default.removeItem(at: receipt) }
        let deadline = Date().addingTimeInterval(timeout - 1)
        return try runSender(
            ["request", action, direction.rawValue, receipt.path, token, String(deadline.timeIntervalSince1970)],
            home: home,
            port: port,
            yabai: yabai,
            timeout: timeout
        )
    }

    func connectToReceiver() throws -> Int32 {
        for _ in 0..<100 {
            if let descriptor = try? connect(to: port) { return descriptor }
            usleep(10_000)
        }
        throw CenterTestError.portUnavailable
    }

    func makeYabai() throws -> URL {
        let executable = root.appendingPathComponent("yabai")
        let script = """
        #!/bin/sh
        printf '%s\\n' "$*" >> "$UNIVERSAL_CONTROL_TEST_YABAI_LOG"
        case "$*" in
          *"--displays id,index --display west") printf '%s' '{"id":43,"index":2}' ;;
          *"--displays id,index --display east") printf '%s\\n' 'could not locate a eastward display.' >&2; exit 1 ;;
          *"--displays id,index"*) printf '%s' '[{"id":42,"index":1}]' ;;
          *"--window mouse"*) printf '%s\\n' 'could not locate a window below the cursor.' >&2; exit 1 ;;
          *"--spaces index,is-visible"*) printf '%s' '[{"index":1,"is-visible":true}]' ;;
          *"--space 1"*) printf '%s' '[]' ;;
        esac
        """
        try Data(script.utf8).write(to: executable)
        guard chmod(executable.path, 0o755) == 0 else { throw CenterTestError.binaryNotFound }
        return executable
    }

    private func environment(home: URL, port: UInt16 = 0, yabai: URL? = nil) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        environment["UNIVERSAL_CONTROL_CENTER_PORT"] = String(port == 0 ? self.port : port)
        environment["UNIVERSAL_CONTROL_TEST"] = "1"
        if let yabai {
            environment["UNIVERSAL_CONTROL_YABAI"] = yabai.path
            environment["UNIVERSAL_CONTROL_TEST_YABAI_LOG"] = yabaiLog.path
        }
        return environment
    }

    private func writePeer(home: URL, direction: PeerDirection, key: Data) throws {
        let paths = RuntimePaths(home: home)
        try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)
        let peer = try Peer(direction: direction, host: "127.0.0.1", key: key)
        try peer.serialized.write(to: paths.peerURL(for: direction), options: .atomic)
        guard chmod(paths.peerURL(for: direction).path, 0o600) == 0 else {
            throw CenterTestError.binaryNotFound
        }
    }

    private static func findCenterBinary() throws -> URL {
        do {
            return try testProductURL("local.universal-control.receiver")
        } catch {
            throw CenterTestError.binaryNotFound
        }
    }
}

private final class InvalidReplyServer: @unchecked Sendable {
    let descriptor: Int32
    let port: UInt16
    private let finished = DispatchSemaphore(value: 0)

    init() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        self.descriptor = descriptor
        guard descriptor >= 0 else { throw CenterTestError.portUnavailable }

        var address = ipv4Address(port: 0)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(descriptor, 1) == 0 else {
            close(descriptor)
            throw CenterTestError.portUnavailable
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard result == 0 else {
            close(descriptor)
            throw CenterTestError.portUnavailable
        }
        port = UInt16(bigEndian: address.sin_port)
    }

    deinit { close(descriptor) }

    func start() {
        DispatchQueue.global().async { [self] in
            defer { finished.signal() }
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            defer { close(client) }
            try? sendAll(Data(repeating: 0, count: 16), on: client)
            _ = try? readExactly(client, count: 57)
            try? sendAll(Data([1] + Array(repeating: 0, count: 32)), on: client)
        }
    }

    func wait() {
        _ = finished.wait(timeout: .now() + 5)
    }
}

@Test
func centerRejectsAnInvalidRequestProof() throws {
    let fixture = try CenterFixture()
    let wrongKey = Data(repeating: 0x22, count: 32)
    try fixture.writeSenderKey(wrongKey)
    try fixture.startReceiver()

    let result = try fixture.runRequest("ping")

    #expect(result.status != 0)
    #expect(!result.error.contains(wrongKey.map { String(format: "%02x", $0) }.joined()))
}

@Test
func westRequestTargetsTheWestDisplay() throws {
    let fixture = try CenterFixture()
    let yabai = try fixture.makeYabai()
    try fixture.startReceiver(yabai: yabai)

    let result = try fixture.runRequest("west", yabai: yabai)
    let log = try String(contentsOf: fixture.yabaiLog, encoding: .utf8)

    #expect(result.status == 0)
    #expect(log.contains("--display west"))
    #expect(log.contains("--spaces index,is-visible --display 2"))
}

@Test
func eastRequestReportsTheEdgeToTheKeyboardOwner() throws {
    let fixture = try CenterFixture()
    let yabai = try fixture.makeYabai()
    try fixture.startReceiver(yabai: yabai)
    let paths = RuntimePaths(home: fixture.senderHome)
    let peer = try #require(try Peer.load(direction: .west, from: paths))
    let launcher = CenterLauncher(paths: paths) { arguments in
        let result = try fixture.runSender(arguments, yabai: yabai)
        try #require(result.status == 0)
    }

    let result = try launcher.request(.east, peer: peer, deadline: Date().addingTimeInterval(5))

    #expect(result == .edge)
}

@Test
func centerRejectsAnInvalidArrivalProofWithoutFocusing() throws {
    let fixture = try CenterFixture()
    let yabai = try fixture.makeYabai()
    let wrongKey = Data(repeating: 0x22, count: 32)
    try fixture.writeSenderKey(wrongKey)
    try fixture.startReceiver(yabai: yabai)

    let result = try fixture.runRequest("send", yabai: yabai)
    let log = (try? String(contentsOf: fixture.yabaiLog, encoding: .utf8)) ?? ""

    #expect(result.status != 0)
    #expect(log.isEmpty)
}

@Test
func centerRejectsAnInvalidReplyProof() throws {
    let fixture = try CenterFixture()
    let server = try InvalidReplyServer()
    server.start()

    let result = try fixture.runRequest("ping", port: server.port)
    server.wait()

    #expect(result.status != 0)
    #expect(result.error.contains("invalid reply"))
}

@Test
func centerReturnsAProofForAnExpiredRequest() throws {
    let fixture = try CenterFixture()
    try fixture.startReceiver()
    let descriptor = try fixture.connectToReceiver()
    defer { close(descriptor) }

    let challenge = try readExactly(descriptor, count: 16)
    let request = Data([1]) + Data(repeating: 0, count: 8 + 16)
    try sendAll(request + proof(for: request + challenge, key: fixture.key), on: descriptor)
    let reply = try readExactly(descriptor, count: 33)
    let expected = Data([0]) + proof(for: request + challenge + Data([0]), key: fixture.key)

    #expect(reply == expected)
}

@Test
func centerAcceptsAuthenticatedArrivalWithoutARealDesktop() throws {
    let fixture = try CenterFixture()
    let yabai = try fixture.makeYabai()
    try fixture.startReceiver(yabai: yabai)

    let result = try fixture.runRequest("send", yabai: yabai)
    let log = try String(contentsOf: fixture.yabaiLog, encoding: .utf8)

    #expect(result.status == 0)
    #expect(log.contains("--displays id,index"))
}

@Test
func centerRejectsAStaleKeyAfterRotationAndAcceptsTheNewKey() throws {
    let fixture = try CenterFixture()
    let newKey = Data(repeating: 0x33, count: 32)
    try fixture.startReceiver()
    #expect(try fixture.runRequest("ping").status == 0)

    fixture.stopReceiver()
    try fixture.writeReceiverKey(newKey)
    try fixture.startReceiver()
    let stale = try fixture.runRequest("ping")
    #expect(stale.status != 0)
    try fixture.writeSenderKey(newKey)
    #expect(try fixture.runRequest("ping").status == 0)
}

@Test
func centerRotatesOneEdgeWithoutAffectingTheOtherEdge() throws {
    let fixture = try CenterFixture()
    let secondKey = Data(repeating: 0x22, count: 32)
    let newKey = Data(repeating: 0x33, count: 32)
    try fixture.writeReceiverKey(secondKey, direction: .west)
    try fixture.writeSenderKey(secondKey, direction: .east)
    try fixture.startReceiver()
    #expect(try fixture.runRequest("ping").status == 0)
    #expect(try fixture.runRequest("ping", direction: .east).status == 0)

    fixture.stopReceiver()
    try fixture.writeReceiverKey(newKey, direction: .east)
    try fixture.startReceiver()
    let stale = try fixture.runRequest("ping")
    #expect(stale.status != 0)

    try fixture.writeSenderKey(newKey, direction: .west)
    #expect(try fixture.runRequest("ping").status == 0)
    #expect(try fixture.runRequest("ping", direction: .east).status == 0)
}
