import Darwin
import Foundation
import Testing
@testable import UniversalControl
@testable import UniversalControlCore

private let lifecycleKey = String(repeating: "a", count: 64)

private final class LifecycleFixture {
    let root: URL
    let paths: RuntimePaths
    let releaseRoot: URL
    let releaseApp: URL
    var centerJobOutput: String?
    var handoffJobOutput: String?
    var centerJobUnknown = false
    var centerJobUnknownOnPrint: Int?
    private var centerJobPrintCount = 0
    var handoffJobUnknown = false
    var lsofStatus: Int32 = 1
    var lsofOutput: String?
    var listenerExecutable: String?
    var centerJobResponsesAfterBootstrap = [String?]()
    var centerJobResponses = [String?]()
    var readyStatus: Int32 = 0
    var pointerStatus: Int32 = 0
    var pointerOutput = "local\n"
    var validationStatus: Int32 = 0
    var codesignStatuses = [Int32]()
    var authorizationStatus: Int32 = 0
    var bootstrapStatus: Int32 = 0
    var bootoutStatus: Int32 = 0
    var keepJobsLoadedAfterBootout = false
    var keepProcessesAliveAfterBootout = false
    var probeMutationLock = false
    var mutationLockWasHeld = false
    var trashStatus: Int32 = 0
    var trashSnapshots = [String: String]()
    var events = [String]()
    private var socketDescriptor: Int32 = -1

    init() throws {
        let identifier = String(UUID().uuidString.prefix(8))
        root = URL(fileURLWithPath: "/private/var/tmp/u-\(identifier)")
        paths = RuntimePaths(
            home: root.appendingPathComponent("home"),
            systemRoot: URL(fileURLWithPath: "/private/var/tmp/s-\(identifier)")
        )
        releaseRoot = root.appendingPathComponent("release")
        releaseApp = root.appendingPathComponent("release-app/universal-control-receiver.app")
        try FileManager.default.createDirectory(at: paths.runtimeDirectory, withIntermediateDirectories: true)
    }

    deinit {
        if socketDescriptor >= 0 { close(socketDescriptor) }
        try? FileManager.default.removeItem(at: paths.handoffSocket)
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: paths.systemRoot)
    }

    func commands() -> SystemCommands {
        SystemCommands(
            runner: { [self] executable, arguments in
                events.append("\(executable) \(arguments.joined(separator: " "))")
                if executable == "/fake/sudo" {
                    if arguments == ["-v"] { return CommandResult(status: authorizationStatus) }
                    guard let command = arguments.first else { return CommandResult(status: 64) }
                    switch command {
                    case "/fake/launchctl":
                        return launchctl(Array(arguments.dropFirst()))
                    case "/usr/bin/install":
                        return installCommand(Array(arguments.dropFirst()))
                    case "/bin/mkdir":
                        return mkdirCommand(Array(arguments.dropFirst()))
                    case "/usr/bin/trash":
                        return trashCommand(Array(arguments.dropFirst()))
                    default:
                        return CommandResult(status: 64)
                    }
                }
                if executable == "/fake/launchctl" {
                    if arguments == ["bootstrap", "gui/\(getuid())", paths.centerPlist.path] {
                        probeLockIfNeeded()
                    }
                    return launchctl(arguments)
                }
                if executable == "/usr/bin/codesign" {
                    return CommandResult(status: codesignStatuses.isEmpty ? 0 : codesignStatuses.removeFirst())
                }
                if executable == "/usr/bin/ditto" { return dittoCommand(arguments) }
                if executable == "/usr/bin/install" { return installCommand(arguments) }
                if executable == "/bin/mkdir" { return mkdirCommand(arguments) }
                if executable == "/usr/bin/trash" { return trashCommand(arguments) }
                if executable == "/fake/lsof" {
                    let output = lsofOutput ?? "p4321\nu\(getuid())\n"
                    return CommandResult(status: lsofStatus, output: output)
                }
                if executable == paths.handoffClient.path && arguments == ["ready"] {
                    return CommandResult(status: readyStatus)
                }
                if executable == paths.handoffClient.path && arguments == ["status"] {
                    return CommandResult(status: pointerStatus, output: pointerOutput)
                }
                if executable.hasSuffix("/local.universal-control.receiver") && arguments.first == "validate" {
                    return CommandResult(status: validationStatus)
                }
                return CommandResult(status: 0)
            },
            consoleUID: getuid(),
            launchctl: "/fake/launchctl",
            lsof: "/fake/lsof",
            sudo: "/fake/sudo",
            processIsAlive: { [self] _ in keepProcessesAliveAfterBootout },
            executablePath: { [self] _ in listenerExecutable ?? paths.centerBinary.path }
        )
    }

    private func launchctl(_ arguments: [String]) -> CommandResult {
        let centerJob = "gui/\(getuid())/local.universal-control.receiver"
        if arguments == ["print", "gui/\(getuid())"] {
            return CommandResult(status: 0)
        }
        if arguments == ["print", centerJob] {
            centerJobPrintCount += 1
            if centerJobUnknownOnPrint == centerJobPrintCount {
                return jobResult(name: centerJob, output: nil, unknown: true)
            }
            if !centerJobResponses.isEmpty { centerJobOutput = centerJobResponses.removeFirst() }
            return jobResult(name: centerJob, output: centerJobOutput, unknown: centerJobUnknown)
        }
        if arguments == ["print", "system/local.universal-control.handoff"] {
            return jobResult(
                name: "system/local.universal-control.handoff",
                output: handoffJobOutput,
                unknown: handoffJobUnknown
            )
        }
        if arguments == ["bootstrap", "system", paths.handoffPlist.path] {
            guard bootstrapStatus == 0 else { return CommandResult(status: bootstrapStatus) }
            handoffJobOutput = "program = \(paths.handoffHelper.path)\narguments = {\n\(paths.handoffHelper.path)\nserve\n\(getuid())\n}\n"
            if !pathPresent(paths.handoffSocket) { try? createSocket() }
            return CommandResult(status: 0)
        }
        if arguments == ["bootstrap", "gui/\(getuid())", paths.centerPlist.path] {
            guard bootstrapStatus == 0 else { return CommandResult(status: bootstrapStatus) }
            centerJobOutput = "program = \(paths.centerBinary.path)\narguments = {\n\(paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
            centerJobResponses = centerJobResponsesAfterBootstrap
            return CommandResult(status: 0)
        }
        if arguments == ["bootout", centerJob] {
            guard bootoutStatus == 0 else { return CommandResult(status: bootoutStatus) }
            if !keepJobsLoadedAfterBootout { centerJobOutput = nil }
            return CommandResult(status: 0)
        }
        if arguments == ["bootout", "system/local.universal-control.handoff"] {
            guard bootoutStatus == 0 else { return CommandResult(status: bootoutStatus) }
            if !keepJobsLoadedAfterBootout { handoffJobOutput = nil }
            return CommandResult(status: 0)
        }
        return CommandResult(status: 0)
    }

    func installHandoff() throws {
        try writeExecutable(paths.handoffHelper, contents: "handoff")
        try writeExecutable(paths.handoffClient, contents: "client")
        try writeHandoffPlist(
            paths.handoffPlist,
            helper: paths.handoffHelper.path,
            uid: getuid()
        )
        try createSocket()
        handoffJobOutput = "program = \(paths.handoffHelper.path)\narguments = {\n\(paths.handoffHelper.path)\nserve\n\(getuid())\n}\n"
    }

    func installCenter() throws {
        try FileManager.default.createDirectory(at: paths.centerApp, withIntermediateDirectories: true)
        try writeExecutable(paths.centerBinary, contents: "center")
    }

    func installCenterPlist() throws {
        try writePlist(
            paths.centerPlist,
            label: "local.universal-control.receiver",
            arguments: [paths.centerBinary.path, "listen"]
        )
        try #require(chmod(paths.centerPlist.path, 0o600) == 0)
    }

    func installRelease() throws -> ReleaseArtifacts {
        try writeExecutable(releaseRoot.appendingPathComponent("universal-control"), contents: "cli")
        try writeExecutable(releaseRoot.appendingPathComponent("universal-control-handoff"), contents: "handoff")
        try writeExecutable(releaseApp.appendingPathComponent("Contents/MacOS/local.universal-control.receiver"), contents: "receiver")
        try Data("archive".utf8).write(to: releaseRoot.appendingPathComponent("universal-control-receiver.app.zip"))
        return ReleaseArtifacts(root: releaseRoot)
    }

    func writePeer(
        _ direction: PeerDirection,
        host: String = "peer.example",
        key: String = lifecycleKey,
        mode: Int32 = 0o600
    ) throws {
        let file = paths.peerURL(for: direction)
        try Data("\(host)\n\(key)\n".utf8).write(to: file)
        try #require(chmod(file.path, mode_t(mode)) == 0)
    }

    func writeKey(_ file: URL, key: String = lifecycleKey, mode: Int32 = 0o600) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("\(key)\n".utf8).write(to: file)
        try #require(chmod(file.path, mode_t(mode)) == 0)
    }

    func pairBoth() throws {
        try writePeer(.west)
        try writePeer(.east, key: String(lifecycleKey.dropLast()) + "0")
        try installCenterPlist()
        centerJobOutput = "program = \(paths.centerBinary.path)\narguments = {\n\(paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
        lsofStatus = 0
    }

    private func jobResult(name: String, output: String?, unknown: Bool) -> CommandResult {
        if unknown {
            return CommandResult(status: 5, error: "launchctl could not inspect \(name)")
        }
        if let output { return CommandResult(status: 0, output: output) }
        let parts = name.split(separator: "/")
        let label = parts.last.map(String.init) ?? name
        let domain = parts.dropLast().joined(separator: "/")
        return CommandResult(
            status: 1,
            error: "Could not find service \"\(label)\" in domain \(domain)\n"
        )
    }

    private func dittoCommand(_ arguments: [String]) -> CommandResult {
        do {
            if arguments.count == 4, arguments[0] == "-x", arguments[1] == "-k" {
                let destination = URL(fileURLWithPath: arguments[3]).appendingPathComponent("universal-control-receiver.app")
                try FileManager.default.copyItem(at: releaseApp, to: destination)
            } else if arguments.count == 2 {
                let source = URL(fileURLWithPath: arguments[0])
                let destination = URL(fileURLWithPath: arguments[1])
                try mergeCopy(source: source, to: destination)
            } else {
                return CommandResult(status: 64)
            }
            return CommandResult(status: 0)
        } catch {
            return CommandResult(status: 1, error: error.localizedDescription)
        }
    }

    private func mergeCopy(source: URL, to destination: URL) throws {
        var sourceMetadata = stat()
        try #require(lstat(source.path, &sourceMetadata) == 0)
        if (sourceMetadata.st_mode & S_IFMT) == S_IFDIR {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            for item in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                let target = destination.appendingPathComponent(item.lastPathComponent)
                if pathPresent(target) { try FileManager.default.removeItem(at: target) }
                try mergeCopy(source: item, to: target)
            }
        } else {
            if pathPresent(destination) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    private func installCommand(_ arguments: [String]) -> CommandResult {
        do {
            var mode: mode_t = 0o644
            var index = 0
            while index < arguments.count - 2 {
                switch arguments[index] {
                case "-m":
                    guard let value = mode_t(arguments[index + 1], radix: 8) else { return CommandResult(status: 64) }
                    mode = value
                    index += 2
                case "-o", "-g":
                    index += 2
                default:
                    return CommandResult(status: 64)
                }
            }
            let source = URL(fileURLWithPath: arguments[arguments.count - 2])
            let destination = URL(fileURLWithPath: arguments[arguments.count - 1])
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if pathPresent(destination) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: source, to: destination)
            guard chmod(destination.path, mode) == 0 else { return CommandResult(status: 1) }
            return CommandResult(status: 0)
        } catch {
            return CommandResult(status: 1, error: error.localizedDescription)
        }
    }

    private func mkdirCommand(_ arguments: [String]) -> CommandResult {
        do {
            let path = URL(fileURLWithPath: arguments.last ?? "")
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            return CommandResult(status: 0)
        } catch {
            return CommandResult(status: 1, error: error.localizedDescription)
        }
    }

    private func probeLockIfNeeded() {
        guard probeMutationLock, !mutationLockWasHeld else { return }
        do {
            let probe = try MutationLock(url: mutationLockURL, timeout: 0)
            _ = probe
        } catch {
            mutationLockWasHeld = true
        }
    }

    private func trashCommand(_ arguments: [String]) -> CommandResult {
        do {
            probeLockIfNeeded()
            guard trashStatus == 0 else { return CommandResult(status: trashStatus) }
            var missing = false
            for argument in arguments {
                let url = URL(fileURLWithPath: argument)
                guard pathPresent(url) else {
                    missing = true
                    continue
                }
                if let data = try? Data(contentsOf: url), let contents = String(data: data, encoding: .utf8) {
                    trashSnapshots[url.path] = contents
                }
                try FileManager.default.removeItem(at: url)
            }
            return CommandResult(status: missing ? 5 : 0)
        } catch {
            return CommandResult(status: 1, error: error.localizedDescription)
        }
    }

    private func pathPresent(_ url: URL) -> Bool {
        var metadata = stat()
        return lstat(url.path, &metadata) == 0
    }

    private func writeExecutable(_ url: URL, contents: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        try #require(chmod(url.path, 0o755) == 0)
    }

    private func writePlist(_ url: URL, label: String, arguments: [String]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = ["Label": label, "ProgramArguments": arguments]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url)
    }

    private func writeHandoffPlist(_ url: URL, helper: String, uid: uid_t) throws {
        let label = "local.universal-control.handoff"
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [helper, "serve", String(uid)],
            "KeepAlive": true,
            "ProcessType": "Interactive",
            "Sockets": [
                "Control": [
                    "SockPathName": "/var/run/\(label).sock",
                    "SockPathOwner": Int(uid),
                    "SockPathMode": 384,
                ],
            ],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url)
    }

    func readPlist(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(value as? [String: Any])
    }

    private func createSocket() throws {
        try FileManager.default.createDirectory(at: paths.handoffSocket.deletingLastPathComponent(), withIntermediateDirectories: true)
        socketDescriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(socketDescriptor >= 0)

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(paths.handoffSocket.path.utf8) + [0]
        try #require(bytes.count <= MemoryLayout.size(ofValue: address.sun_path))
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.initializeMemory(as: UInt8.self, repeating: 0)
            buffer.copyBytes(from: bytes)
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socketDescriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(result == 0)
        try #require(chmod(paths.handoffSocket.path, 0o600) == 0)
    }

    func cleanupController() throws -> CleanupController {
        CleanupController(
            inventory: try LifecycleInventory(paths: paths, commands: commands()),
            systemOwner: getuid()
        )
    }

    var mutationLockURL: URL {
        paths.home.appendingPathComponent(".universal-control.lifecycle.lock")
    }

    func pairingController(
        keyInput: String? = nil,
        confirmation: Bool = true,
        hostname: String = "local.example"
    ) throws -> PairingController {
        PairingController(
            inventory: try LifecycleInventory(paths: paths, commands: commands()),
            keyReader: { _ in keyInput },
            confirmation: { _ in confirmation },
            hostname: { hostname }
        )
    }

    func swapController() throws -> SwapController {
        SwapController(inventory: try LifecycleInventory(paths: paths, commands: commands()))
    }
}

@Test
func doctorAcceptsAnAbsentInstallationWithoutNetworkChecks() throws {
    let fixture = try LifecycleFixture()
    var networkChecks = 0
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), networkCheck: { _ in
        networkChecks += 1
    })

    let summary = inspector.inspect(localOnly: false)

    #expect(summary.contains("not installed"))
    #expect(inspector.findings.isEmpty)
    #expect(networkChecks == 0)
}

@Test
func doctorAcceptsAHealthyUnpairedInstallation() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    var networkChecks = 0
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), networkCheck: { _ in
        networkChecks += 1
    })

    let summary = inspector.inspect(localOnly: false)

    #expect(summary.contains("unpaired"))
    #expect(inspector.findings.isEmpty)
    #expect(networkChecks == 0)
}

@Test
func doctorChecksEveryHealthyPeer() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    var networkChecks = 0
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), networkCheck: { _ in
        networkChecks += 1
    })

    let summary = inspector.inspect(localOnly: false)

    #expect(summary.contains("paired for: west east"))
    #expect(inspector.findings.isEmpty)
    #expect(networkChecks == 2)
    #expect(inspector.doctorLines().contains("Handoff: ready"))
    #expect(inspector.doctorLines().contains("Receiver: running, listener listening"))
    #expect(inspector.doctorLines().contains("Peer west: credentials valid, authenticated reply received"))
    #expect(inspector.doctorLines().contains("Peer east: credentials valid, authenticated reply received"))
}

@Test
func doctorReportsConcurrentLifecycleFaults() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.writePeer(.west, mode: 0o644)
    try fixture.writePeer(.east)
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = /foreign/receiver\narguments = {\n/foreign/receiver\nlisten\n}\npid = 4321\n"
    fixture.handoffJobOutput = "program = /foreign/handoff\narguments = {\n/foreign/handoff\nserve\n999\n}\n"
    fixture.lsofStatus = 0
    fixture.validationStatus = 1
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()))

    _ = inspector.inspect(localOnly: false)
    let findings = inspector.findings.joined(separator: "\n")

    #expect(findings.contains("west pairing must have mode 0600"))
    #expect(findings.contains("east pairing is invalid"))
    #expect(findings.contains("receiver launch agent has an unexpected target"))
    #expect(findings.contains("handoff launch daemon has an unexpected target"))
    #expect(findings.contains("stale receiver listener"))
}

@Test
func doctorReportsLocalAndRemoteFailuresTogether() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.lsofStatus = 1
    var inspector = try LifecycleInspector(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        networkCheck: { _ in throw LifecycleError.inspectionFailed("peer unavailable") }
    )

    _ = inspector.inspect(localOnly: false)
    let findings = inspector.findings.joined(separator: "\n")

    #expect(findings.contains("receiver is not listening on TCP port 49372"))
    #expect(findings.contains("west peer did not reply"))
    #expect(findings.contains("east peer did not reply"))
    #expect(findings.contains(
        "Check the peer and Local Network access on both Macs, then retry universal-control ping west"
    ))
    #expect(findings.contains(
        "Check the peer and Local Network access on both Macs, then retry universal-control ping east"
    ))
}

@Test
func statusDistinguishesStoppedServicesAndDoesNotPing() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.centerJobOutput = nil
    fixture.handoffJobOutput = nil
    fixture.lsofStatus = 1
    fixture.readyStatus = 1
    fixture.pointerStatus = 1
    var networkChecks = 0
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), networkCheck: { _ in
        networkChecks += 1
    })

    let summary = inspector.inspect(localOnly: true)
    let lines = inspector.statusLines().joined(separator: "\n")

    #expect(summary.contains("paired for: west east"))
    #expect(inspector.findings.isEmpty)
    #expect(lines.contains("Handoff service: stopped"))
    #expect(lines.contains("Receiver service: stopped"))
    #expect(lines.contains("Receiver listener: stopped"))
    #expect(lines.contains("Pointer: unknown"))
    #expect(networkChecks == 0)
}

@Test
func statusReportsLoadedServicesWithoutPIDsAsLoaded() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()))

    _ = inspector.inspect(localOnly: true)

    #expect(inspector.handoffServiceState == "loaded")
    #expect(inspector.centerServiceState == "running")
}

@Test
func statusDoesNotCallAnUnrelatedPortListenerTheReceiver() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.centerJobOutput = nil
    fixture.lsofStatus = 0
    fixture.listenerExecutable = "/foreign/other-process"
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()))

    _ = inspector.inspect(localOnly: true)

    #expect(inspector.listenerState == "occupied")
    #expect(inspector.findings.contains("TCP port 49372 is occupied by another process"))
}

@Test
func statusAcceptsAnAbsentHandoffSocketWhenTheServiceIsStopped() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    try FileManager.default.removeItem(at: fixture.paths.handoffSocket)
    fixture.centerJobOutput = nil
    fixture.handoffJobOutput = nil
    fixture.lsofStatus = 1
    fixture.readyStatus = 1
    fixture.pointerStatus = 1
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()))

    _ = inspector.inspect(localOnly: true)

    #expect(inspector.findings.isEmpty)
    #expect(inspector.handoffServiceState == "stopped")
}

@Test
func doctorReportsAnAbsentHandoffSocketWhenTheServiceIsLoaded() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try FileManager.default.removeItem(at: fixture.paths.handoffSocket)
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()))

    _ = inspector.inspect(localOnly: true)

    #expect(inspector.findings.contains("the handoff socket is missing or unsafe"))
}

@Test
func doctorRejectsAnUnsafeHandoffSocketMode() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try #require(chmod(fixture.paths.handoffSocket.path, 0o644) == 0)
    var inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()))

    _ = inspector.inspect(localOnly: true)

    #expect(inspector.findings.contains("the handoff socket is missing or unsafe"))
}

@Test
func peersListsValidHostsAndHidesUnsafeFiles() throws {
    let fixture = try LifecycleFixture()
    try fixture.writePeer(.west, mode: 0o644)
    try fixture.writePeer(.east)
    let inspector = try LifecycleInspector(inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()))

    let report = inspector.peerReport()

    #expect(report.lines == ["west: unsafe", "east: peer.example"])
    #expect(report.failed)
}

@Test
func restartUsesReverseStopAndForwardStartOrder() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), systemOwner: getuid()
    )

    let output = try controller.perform(.restart, component: nil)
    let serviceOperations = fixture.events.filter { $0.contains(" bootout ") || $0.contains(" bootstrap ") }

    #expect(serviceOperations == [
        "/fake/launchctl bootout gui/\(getuid())/local.universal-control.receiver",
        "/fake/sudo /fake/launchctl bootout system/local.universal-control.handoff",
        "/fake/sudo /fake/launchctl bootstrap system \(fixture.paths.handoffPlist.path)",
        "/fake/launchctl bootstrap gui/\(getuid()) \(fixture.paths.centerPlist.path)",
    ])
    #expect(fixture.events.contains("/fake/sudo -v"))
    #expect(output.contains("Handoff service restarted."))
    #expect(output.contains("Receiver service restarted."))
}

@Test
func repeatedStopIsSuccessfulAndDoesNotMutateStoppedServices() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), systemOwner: getuid()
    )

    _ = try controller.perform(.stop, component: nil)
    fixture.events.removeAll()
    let output = try controller.perform(.stop, component: nil)

    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(output.contains("service stopped"))
}

@Test
func centerOnlyRestartDoesNotRequestSystemAuthorization() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    _ = try controller.perform(.restart, component: .receiver)

    #expect(!fixture.events.contains("/fake/sudo -v"))
    #expect(fixture.events.contains { $0.contains(" bootout gui/") })
    #expect(fixture.events.contains { $0.contains(" bootstrap gui/") })
}

@Test
func centerOnlyRestartIgnoresAnUnselectedForeignHandoffJob() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.handoffJobOutput = "program = /foreign/handoff\n"
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    _ = try controller.perform(.restart, component: .receiver)

    #expect(!fixture.events.contains("/fake/sudo -v"))
    #expect(fixture.events.contains { $0.contains(" bootout gui/") })
    #expect(fixture.events.contains { $0.contains(" bootstrap gui/") })
}

@Test
func deniedSystemAuthorizationMakesNoServiceChanges() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.authorizationStatus = 1
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.restart, component: nil)
        Issue.record("restart unexpectedly succeeded after authorization denial")
    } catch {
        #expect(error.localizedDescription.contains("authorization was denied"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(!fixture.events.contains { $0.contains(" bootstrap ") })
}

@Test
func startRejectsOverriddenHandoffProgramBeforeBootstrap() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    fixture.handoffJobOutput = nil
    let url = fixture.paths.handoffPlist
    var plist = try fixture.readPlist(url)
    plist["Program"] = "/foreign/helper"
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), systemOwner: getuid()
    )
    #expect(throws: LifecycleMutationError.self) { try controller.perform(.start, component: .handoff) }
    #expect(!fixture.events.contains { $0.contains(" bootstrap ") })
}

@Test
func startWithoutPeersKeepsTheReceiverInactive() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), systemOwner: getuid()
    )

    let output = try controller.perform(.start, component: nil)

    #expect(output.contains("Receiver service inactive"))
    #expect(!fixture.events.contains { $0.contains(" bootstrap gui/") })
}

@Test
func stopStopsAStaleLoadedReceiverWithoutPeers() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    let output = try controller.perform(.stop, component: .receiver)

    #expect(output.contains("inactive"))
    #expect(fixture.events.contains { $0.contains(" bootout gui/") })
    #expect(fixture.centerJobOutput == nil)
}

@Test(arguments: [ServiceAction.start, .restart])
func startingStopsAStaleLoadedReceiverWithoutPeers(action: ServiceAction) throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    let output = try controller.perform(action, component: .receiver)

    #expect(output.contains("inactive"))
    #expect(fixture.events.contains { $0.contains(" bootout gui/") })
    #expect(fixture.centerJobOutput == nil)
}

@Test
func stopReportsUnknownReceiverState() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    fixture.centerJobUnknownOnPrint = 2
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.stop, component: .receiver)
        Issue.record("stop unexpectedly succeeded with an unknown receiver state")
    } catch {
        #expect(error.localizedDescription.contains("state is unknown"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func foreignJobIsRejectedBeforeServiceChanges() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.centerJobOutput = "program = /foreign/receiver\narguments = {\n/foreign/receiver\nlisten\n}\npid = 4321\n"
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.stop, component: .receiver)
        Issue.record("stop unexpectedly accepted a foreign receiver job")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func lifecycleRejectsAJobWithDuplicateProgramLines() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.centerJobOutput = "program = /foreign/receiver\nprogram = \(fixture.paths.centerBinary.path)\n"
        + "arguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.stop, component: .receiver)
        Issue.record("stop unexpectedly accepted a receiver job with duplicate program lines")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func lifecycleRejectsAJobThatChangesBeforeBootout() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    let expected = "program = \(fixture.paths.centerBinary.path)\n"
        + "arguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let foreign = "program = /foreign/receiver\n"
        + "arguments = {\n/foreign/receiver\nlisten\n}\npid = 4322\n"
    fixture.centerJobResponses = [expected, foreign]
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.stop, component: .receiver)
        Issue.record("stop unexpectedly accepted a changed receiver job")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func missingComponentSuggestsInstallationBeforeServiceChanges() throws {
    let fixture = try LifecycleFixture()
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.start, component: .handoff)
        Issue.record("start unexpectedly succeeded without the handoff runtime")
    } catch {
        #expect(error.localizedDescription.contains("run universal-control install"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootstrap ") })
}

@Test
func handoffStartRequiresReadiness() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    fixture.readyStatus = 1
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()), systemOwner: getuid()
    )

    do {
        _ = try controller.perform(.start, component: .handoff)
        Issue.record("start unexpectedly succeeded without handoff readiness")
    } catch {
        #expect(error.localizedDescription.contains("did not become ready"))
    }
}

@Test
func stopRequiresConfirmedExit() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.keepJobsLoadedAfterBootout = true
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.stop, component: .receiver)
        Issue.record("stop unexpectedly succeeded while the receiver stayed loaded")
    } catch {
        #expect(error.localizedDescription.contains("did not stop correctly"))
    }
    #expect(fixture.events.contains { $0.contains(" bootout gui/") })
}

@Test
func stopRequiresProcessExitAfterTheJobIsRemoved() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.keepProcessesAliveAfterBootout = true
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.stop, component: .receiver)
        Issue.record("stop unexpectedly succeeded while the receiver process stayed alive")
    } catch {
        #expect(error.localizedDescription.contains("did not stop correctly"))
    }
    #expect(fixture.centerJobOutput == nil)
    #expect(fixture.events.contains { $0.contains(" bootout gui/") })
}

@Test
func cleanInstallStartsOnlyTheHandoffService() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try FileManager.default.removeItem(at: fixture.paths.runtimeDirectory)
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    let output = try controller.perform()

    #expect(output.contains("no valid peers"))
    #expect(fixture.handoffJobOutput != nil)
    #expect(fixture.centerJobOutput == nil)
    #expect(FileManager.default.fileExists(atPath: fixture.paths.centerApp.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
    let handoffPlist = try fixture.readPlist(fixture.paths.handoffPlist)
    #expect(handoffPlist["ProgramArguments"] as? [String] == [
        fixture.paths.handoffHelper.path,
        "serve",
        String(getuid()),
    ])
    #expect(handoffPlist["KeepAlive"] as? Bool == true)
    #expect(handoffPlist["ProcessType"] as? String == "Interactive")
    let sockets = try #require(handoffPlist["Sockets"] as? [String: Any])
    let socket = try #require(sockets["Control"] as? [String: Any])
    #expect(socket["SockPathName"] as? String == "/var/run/local.universal-control.handoff.sock")
    #expect(socket["SockPathOwner"] as? Int == Int(getuid()))
    #expect(socket["SockPathMode"] as? Int == 0o600)
    let installedClient = try Data(contentsOf: fixture.paths.handoffClient)
    let releaseClient = try Data(contentsOf: release.handoff)
    #expect(installedClient == releaseClient)
    var socketMetadata = stat()
    try #require(lstat(fixture.paths.handoffSocket.path, &socketMetadata) == 0)
    #expect(socketMetadata.st_uid == getuid())
    #expect((socketMetadata.st_mode & 0o7777) == 0o600)
    #expect(fixture.events.contains { $0 == "/fake/sudo /fake/launchctl enable system/local.universal-control.handoff" })
    #expect(fixture.events.contains { $0.contains("/usr/bin/codesign --verify --strict") })
    #expect(fixture.events.contains { $0.contains(" bootstrap system ") })
    #expect(!fixture.events.contains { $0.contains(" bootstrap gui/") })
}

@Test
func installRejectsAnUnsignedReceiverBeforeStoppingServices() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    fixture.codesignStatuses = [1]
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted an invalid receiver signature")
    } catch {
        #expect(error.localizedDescription.contains("receiver.app signature"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func receiverInstallReplacesTheCompleteBundle() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installCenter()
    let stale = fixture.paths.centerApp.appendingPathComponent("Contents/Resources/stale")
    try FileManager.default.createDirectory(at: stale.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("stale".utf8).write(to: stale)
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    _ = try controller.perform()

    #expect(!FileManager.default.fileExists(atPath: stale.path))
    #expect(fixture.events.filter { $0.contains("/usr/bin/codesign --verify --strict") }.count == 3)
}

@Test
func installUpgradesThePreviousReceiverExecutableInPlace() throws {
    let fixture = try LifecycleFixture()
    let paths = fixture.paths
    try fixture.installCenter()
    try fixture.pairBoth()
    let old = paths.centerApp.appendingPathComponent("Contents/MacOS/universal-control-receiver")
    try FileManager.default.moveItem(at: paths.centerBinary, to: old)
    try RuntimePaths.centerPlistData(executable: old.path).write(to: paths.centerPlist)
    fixture.centerJobOutput = "program = \(old.path)\narguments = {\n\(old.path)\nlisten\n}\npid = 4321\n"
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: paths, commands: fixture.commands()),
        release: fixture.installRelease(), systemOwner: getuid()
    )

    _ = try controller.perform()

    #expect(!FileMetadata.exists(at: old))
    #expect(FileMetadata.isExecutable(at: paths.centerBinary))
    let plist = try fixture.readPlist(paths.centerPlist)
    #expect(plist["ProgramArguments"] as? [String] == [paths.centerBinary.path, "listen"])
    #expect(fixture.centerJobOutput?.contains(paths.centerBinary.path) == true)
}

@Test
func reinstallKeepsBothPairings() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let peers = PeerDirection.allCases.map { fixture.paths.peerURL(for: $0) }
    let saved = try peers.map { try Data(contentsOf: $0) }
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: fixture.installRelease(), systemOwner: getuid()
    )
    _ = try controller.perform()
    #expect(fixture.centerJobOutput != nil)
    #expect(fixture.handoffJobOutput != nil)
    for (url, original) in zip(peers, saved) {
        let unchanged = try Data(contentsOf: url) == original
        #expect(unchanged)
    }
}

@Test
func foreignHandoffPreventsAnyServiceChanges() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.handoffJobOutput = "program = /foreign\n"
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: fixture.installRelease(), systemOwner: getuid()
    )
    do {
        _ = try controller.perform()
        Issue.record("installer accepted a foreign job")
    } catch InstallError.foreignJob("handoff") {}
    #expect(fixture.centerJobOutput != nil)
    #expect(!fixture.events.contains { $0.contains(" bootout ") || $0.contains(" bootstrap ") })
}

@Test
func pairedInstallStartsTheReceiverWithoutNetworkChecks() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.writePeer(.west)
    fixture.lsofStatus = 0
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    let output = try controller.perform()

    #expect(output.contains("services are ready"))
    #expect(fixture.centerJobOutput != nil)
    #expect(FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
    let centerPlist = try fixture.readPlist(fixture.paths.centerPlist)
    #expect(centerPlist["AssociatedBundleIdentifiers"] as? [String] == ["local.universal-control.receiver"])
    #expect(centerPlist["ProgramArguments"] as? [String] == [fixture.paths.centerBinary.path, "listen"])
    #expect(centerPlist["KeepAlive"] as? Bool == true)
    #expect(fixture.events.contains { $0 == "/fake/launchctl enable gui/\(getuid())/local.universal-control.receiver" })
    #expect(fixture.events.contains { $0.contains(" bootstrap gui/") })
    #expect(!fixture.events.contains { $0.contains("ping") })
}

@Test
func installWaitsForAReceiverPIDBeforeCheckingItsListener() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.writePeer(.west)
    fixture.lsofStatus = 0
    fixture.centerJobResponsesAfterBootstrap = [
        "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\n",
        "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n",
    ]
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    let output = try controller.perform()

    #expect(output.contains("services are ready"))
}

@Test
func installRejectsAReceiverListenerWithTheWrongOwner() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.writePeer(.west)
    fixture.lsofStatus = 0
    fixture.lsofOutput = "p4321\nu\(getuid() &+ 1)\n"
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted a foreign listener owner")
    } catch {
        #expect(error.localizedDescription.contains("wrong owner"))
    }
}

@Test
func partialInstallPreservesExistingPairings() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installHandoff()
    try fixture.writePeer(.east)
    fixture.lsofStatus = 0
    let before = try Data(contentsOf: fixture.paths.peerURL(for: .east))
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    _ = try controller.perform()

    let after = try Data(contentsOf: fixture.paths.peerURL(for: .east))
    #expect(after == before)
    #expect(fixture.handoffJobOutput != nil)
}

@Test
func lifecycleStartWaitsForAReceiverPIDBeforeCheckingItsListener() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.lsofStatus = 0
    let valid = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let missingPID = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\n"
    fixture.centerJobResponses = [valid, valid, missingPID, valid]
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    let output = try controller.perform(.start, component: .receiver)

    #expect(output.contains("Receiver service started."))
}

@Test
func lifecycleStartTimesOutWhenTheReceiverNeverListens() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.lsofStatus = 1
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )
    let started = Date()

    do {
        _ = try controller.perform(.start, component: .receiver)
        Issue.record("start unexpectedly succeeded without a listener")
    } catch {
        #expect(error.localizedDescription.contains("did not start correctly"))
    }
    #expect(Date().timeIntervalSince(started) < 3)
}

@Test
func lifecycleStartRejectsAReceiverListenerWithTheWrongOwner() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.lsofStatus = 0
    fixture.lsofOutput = "p4321\nu\(getuid() &+ 1)\n"
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.start, component: .receiver)
        Issue.record("start unexpectedly accepted a foreign listener owner")
    } catch {
        #expect(error.localizedDescription.contains("wrong owner"))
    }
}

@Test
func lifecycleStartRejectsMissingOrMalformedReceiverListenerUIDs() throws {
    for output in [
        "p4321\n",
        "p4321\nu\n",
        "p4321\nunot-a-number\n",
    ] {
        let fixture = try LifecycleFixture()
        try fixture.installCenter()
        try fixture.pairBoth()
        fixture.lsofStatus = 0
        fixture.lsofOutput = output
        let controller = try LifecycleController(
            inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
        )

        do {
            _ = try controller.perform(.start, component: .receiver)
            Issue.record("start unexpectedly accepted an invalid listener owner")
        } catch {
            #expect(error.localizedDescription.contains("wrong owner"))
        }
    }
}

@Test
func lifecycleStartRejectsAReceiverListenerWithTheWrongExecutable() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.lsofStatus = 0
    fixture.listenerExecutable = "/foreign/local.universal-control.receiver"
    let controller = try LifecycleController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands())
    )

    do {
        _ = try controller.perform(.start, component: .receiver)
        Issue.record("start unexpectedly accepted a foreign listener executable")
    } catch {
        #expect(error.localizedDescription.contains("wrong executable"))
    }
}

@Test
func installResolvesArtifactsBesideTheRealExecutable() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    let link = fixture.root.appendingPathComponent("bin/universal-control")
    try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try #require(symlink(release.executable.path, link.path) == 0)

    let resolved = ReleaseArtifacts(executableURL: link)

    #expect(resolved.root.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == release.root.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    #expect(resolved.handoff == release.handoff)
    #expect(resolved.receiverArchive == release.receiverArchive)
}

@Test
func deniedInstallDoesNotStopOrReplaceServices() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installHandoff()
    try fixture.writePeer(.west)
    let previousClient = try Data(contentsOf: fixture.paths.handoffClient)
    fixture.authorizationStatus = 1
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly succeeded after authorization denial")
    } catch {
        #expect(error.localizedDescription.contains("authorization was denied"))
    }
    let currentClient = try Data(contentsOf: fixture.paths.handoffClient)
    #expect(currentClient == previousClient)
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(!fixture.events.contains { $0.contains(" bootstrap ") })
}

@Test
func installRejectsAGroupWritableManagedClientBeforeServiceChanges() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installHandoff()
    try #require(chmod(fixture.paths.handoffClient.path, 0o777) == 0)
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted a writable managed client")
    } catch {
        #expect(error.localizedDescription.contains("handoff client is unsafe"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func installRejectsForeignJobsBeforeServiceChanges() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.centerJobOutput = "program = /foreign/receiver\narguments = {\n/foreign/receiver\nlisten\n}\npid = 4321\n"
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted a foreign receiver job")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(!fixture.events.contains { $0.contains(" bootstrap ") })
}

@Test
func installRejectsAJobThatChangesBeforeBootout() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let expected = "program = \(fixture.paths.centerBinary.path)\n"
        + "arguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let foreign = "program = /foreign/receiver\n"
        + "arguments = {\n/foreign/receiver\nlisten\n}\npid = 4322\n"
    fixture.centerJobResponses = [expected, foreign]
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted a changed receiver job")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func installRejectsSymlinkedRuntimeTargets() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try #require(symlink(fixture.root.path, fixture.paths.centerApp.path) == 0)
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted a symlinked app target")
    } catch {
        #expect(error.localizedDescription.contains("unsafe"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func installRejectsAnUnsafeReceiverBundleComponent() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installCenter()
    let contents = fixture.paths.centerApp.appendingPathComponent("Contents")
    try FileManager.default.removeItem(at: contents)
    try #require(symlink(fixture.root.path, contents.path) == 0)
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid()
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted a symlinked bundle component")
    } catch {
        #expect(error.localizedDescription.contains("unsafe"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(!fixture.events.contains { $0.contains(" bootstrap ") })
}

@Test
func installRejectsAnUnownedSystemTargetBeforeServiceChanges() throws {
    let fixture = try LifecycleFixture()
    let release = try fixture.installRelease()
    try fixture.installHandoff()
    let before = try Data(contentsOf: fixture.paths.handoffHelper)
    let controller = try InstallController(
        inventory: LifecycleInventory(paths: fixture.paths, commands: fixture.commands()),
        release: release,
        systemOwner: getuid() &+ 1
    )

    do {
        _ = try controller.perform()
        Issue.record("install unexpectedly accepted a system target with the wrong owner")
    } catch {
        #expect(error.localizedDescription.contains("owner"))
    }
    #expect(try Data(contentsOf: fixture.paths.handoffHelper) == before)
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(!fixture.events.contains { $0.contains(" bootstrap ") })
}

@Test(arguments: [false, true])
func unpairRestartsADistinctRemainingPeer(alreadyMissing: Bool) throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    if alreadyMissing { try FileManager.default.removeItem(at: fixture.paths.peerURL(for: .west)) }
    let controller = try fixture.cleanupController()

    let output = try controller.unpair(.west)

    #expect(output.contains("east"))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .west).path))
    #expect(FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .east).path))
    #expect(FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
    #expect(fixture.centerJobOutput != nil)
    #expect(fixture.trashSnapshots[fixture.paths.peerURL(for: .west).path] == (alreadyMissing ? nil : ""))
    let serviceOperations = fixture.events.filter { $0.contains(" bootout ") || $0.contains(" bootstrap ") }
    #expect(serviceOperations == [
        "/fake/launchctl bootout gui/\(getuid())/local.universal-control.receiver",
        "/fake/launchctl bootstrap gui/\(getuid()) \(fixture.paths.centerPlist.path)",
    ])
}

@Test(arguments: [false, true])
func selectiveUnpairChecksSurvivorBeforeStopping(missingPlist: Bool) throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    if missingPlist {
        try FileManager.default.removeItem(at: fixture.paths.centerPlist)
    } else {
        try Data("bad".utf8).write(to: fixture.paths.peerURL(for: .east))
    }
    let controller = try fixture.cleanupController()
    #expect(throws: CleanupError.self) { try controller.unpair(.west) }
    #expect(try Peer.load(direction: .west, from: fixture.paths) != nil)
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func selectiveUnpairRejectsSharedKeysBeforeStoppingTheReceiver() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west)
    try fixture.writePeer(.east)
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let controller = try fixture.cleanupController()

    do {
        _ = try controller.unpair(.west)
        Issue.record("unpair unexpectedly accepted shared keys")
    } catch {
        #expect(error.localizedDescription.contains("rotate the keys or use unpair all"))
    }
    #expect(FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .west).path))
    #expect(FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .east).path))
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func unpairAllRemovesSharedKeysAndRetiresTheReceiver() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.writePeer(.west)
    try fixture.writePeer(.east)
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let controller = try fixture.cleanupController()

    _ = try controller.unpair(.all)

    #expect(!FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .west).path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .east).path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
    #expect(fixture.centerJobOutput == nil)
    #expect(fixture.handoffJobOutput != nil)
    #expect(fixture.trashSnapshots[fixture.paths.peerURL(for: .west).path] == "")
    #expect(fixture.trashSnapshots[fixture.paths.peerURL(for: .east).path] == "")
}

@Test
func unpairAllRepeatsSuccessfullyAfterPeersAreRemoved() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    let controller = try fixture.cleanupController()

    _ = try controller.unpair(.all)
    fixture.events.removeAll()
    let output = try controller.unpair(.all)

    #expect(output.contains("No valid peer mappings remain"))
    #expect(!fixture.events.contains { $0.contains(" bootout ") || $0.contains(" bootstrap ") })
    #expect(!fixture.events.contains { $0.contains("/usr/bin/trash") })
}

@Test
func selectiveUnpairRepeatsWhenLastPeerWasRemoved() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west)
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let controller = try fixture.cleanupController()

    _ = try controller.unpair(.west)
    let output = try controller.unpair(.west)

    #expect(output.contains("No valid peer mappings remain"))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
}

@Test
func unpairSucceedsWithoutAnInstalledRuntime() throws {
    let fixture = try LifecycleFixture()
    try FileManager.default.removeItem(at: fixture.paths.runtimeDirectory)
    let controller = try fixture.cleanupController()

    let output = try controller.unpair(.all)

    #expect(output.contains("No valid peer mappings remain"))
}

@Test
func selectiveUnpairWaitsForADelayedReceiverPID() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    let valid = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let missingPID = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\n"
    fixture.centerJobResponsesAfterBootstrap = [missingPID, valid]
    let controller = try fixture.cleanupController()

    let output = try controller.unpair(.west)

    #expect(output.contains("east"))
}

@Test
func selectiveUnpairRejectsAReceiverListenerWithTheWrongOwner() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.lsofStatus = 0
    fixture.lsofOutput = "p4321\nu\(getuid() &+ 1)\n"
    let controller = try fixture.cleanupController()

    do {
        _ = try controller.unpair(.west)
        Issue.record("unpair unexpectedly accepted a foreign receiver listener")
    } catch {
        #expect(error.localizedDescription.contains("wrong owner"))
    }
}

@Test
func unpairPreservesKeysWhenTheReceiverWillNotStop() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.keepJobsLoadedAfterBootout = true
    let beforeWest = try Data(contentsOf: fixture.paths.peerURL(for: .west))
    let beforeEast = try Data(contentsOf: fixture.paths.peerURL(for: .east))
    let controller = try fixture.cleanupController()

    do {
        _ = try controller.unpair(.all)
        Issue.record("unpair unexpectedly succeeded while the receiver stayed loaded")
    } catch {
        #expect(error.localizedDescription.contains("did not stop correctly"))
    }
    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .west)) == beforeWest)
    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .east)) == beforeEast)
    #expect(fixture.trashSnapshots.isEmpty)
}

@Test
func selectiveUnpairRetriesAfterTrashFailure() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.pairBoth()
    let controller = try fixture.cleanupController()
    fixture.trashStatus = 1

    do {
        _ = try controller.unpair(.west)
        Issue.record("unpair unexpectedly succeeded after Trash failure")
    } catch {
        #expect(error.localizedDescription.contains("Trash"))
    }
    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .west)).isEmpty)
    #expect(FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .east).path))
    #expect(fixture.centerJobOutput == nil)

    fixture.trashStatus = 0
    let output = try controller.unpair(.west)

    #expect(output.contains("east"))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .west).path))
    #expect(fixture.centerJobOutput != nil)
    #expect(fixture.trashSnapshots[fixture.paths.peerURL(for: .west).path] == "")
}

@Test
func uninstallStopsBothServicesAndPreservesOnlyUnrelatedFiles() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let unrelated = fixture.paths.runtimeDirectory.appendingPathComponent("unrelated-runtime-file")
    try Data("keep".utf8).write(to: unrelated)
    let controller = try fixture.cleanupController()

    let output = try controller.uninstall()

    #expect(output.contains("uninstalled"))
    #expect(fixture.centerJobOutput == nil)
    #expect(fixture.handoffJobOutput == nil)
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
    #expect(FileManager.default.fileExists(atPath: fixture.paths.runtimeDirectory.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.centerApp.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.handoffClient.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.handoffHelper.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.handoffPlist.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.handoffSocket.path))
    #expect(fixture.trashSnapshots[fixture.paths.peerURL(for: .west).path] == "")
    #expect(fixture.trashSnapshots[fixture.paths.peerURL(for: .east).path] == "")
    let serviceOperations = fixture.events.filter { $0.contains(" bootout ") }
    #expect(serviceOperations == [
        "/fake/launchctl bootout gui/\(getuid())/local.universal-control.receiver",
        "/fake/sudo /fake/launchctl bootout system/local.universal-control.handoff",
    ])
}

@Test
func uninstallRejectsForeignJobsBeforeStoppingAnything() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.centerJobOutput = "program = /foreign/receiver\narguments = {\n/foreign/receiver\nlisten\n}\npid = 4321\n"
    let controller = try fixture.cleanupController()

    do {
        _ = try controller.uninstall()
        Issue.record("uninstall unexpectedly accepted a foreign receiver job")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .west).path))
}

@Test
func uninstallRejectsAJobThatChangesBeforeBootout() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let expected = "program = \(fixture.paths.centerBinary.path)\n"
        + "arguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let foreign = "program = /foreign/receiver\n"
        + "arguments = {\n/foreign/receiver\nlisten\n}\npid = 4322\n"
    fixture.centerJobResponses = [expected, expected, foreign]
    let controller = try fixture.cleanupController()

    do {
        _ = try controller.uninstall()
        Issue.record("uninstall unexpectedly accepted a changed receiver job")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func uninstallRejectsAMultiplyLinkedManagedClientBeforeStoppingAnything() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    let hardLink = fixture.root.appendingPathComponent("handoff-client-link")
    try #require(link(fixture.paths.handoffClient.path, hardLink.path) == 0)
    let controller = try fixture.cleanupController()

    do {
        _ = try controller.uninstall()
        Issue.record("uninstall unexpectedly accepted a multiply linked client")
    } catch {
        #expect(error.localizedDescription.contains("handoff client is unsafe"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func uninstallRejectsAuthorizationDenialBeforeStoppingAnything() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.authorizationStatus = 1
    let controller = try fixture.cleanupController()

    do {
        _ = try controller.uninstall()
        Issue.record("uninstall unexpectedly succeeded after sudo denial")
    } catch {
        #expect(error.localizedDescription.contains("sudo authorization was denied"))
    }
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(fixture.handoffJobOutput != nil)
    #expect(FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
}

@Test
func uninstallRetriesAfterTrashFailure() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let controller = try fixture.cleanupController()
    fixture.trashStatus = 1

    do {
        _ = try controller.uninstall()
        Issue.record("uninstall unexpectedly succeeded after Trash failure")
    } catch {
        #expect(error.localizedDescription.contains("Trash"))
    }
    #expect(!fixture.events.isEmpty)
    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .west)).isEmpty)

    fixture.trashStatus = 0
    _ = try controller.uninstall()

    #expect(!FileManager.default.fileExists(atPath: fixture.paths.centerApp.path))
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.handoffHelper.path))
}

@Test
func uninstallRepeatsSuccessfullyAfterRemoval() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    let controller = try fixture.cleanupController()

    _ = try controller.uninstall()
    fixture.events.removeAll()
    _ = try controller.uninstall()

    #expect(!fixture.events.contains { $0.contains(" bootout ") })
    #expect(fixture.centerJobOutput == nil)
    #expect(fixture.handoffJobOutput == nil)
}

@Test
func uninstallKeepsMutationLockHeldThroughCleanup() throws {
    let fixture = try LifecycleFixture()
    try fixture.installHandoff()
    try fixture.installCenter()
    try fixture.pairBoth()
    fixture.probeMutationLock = true
    let controller = try fixture.cleanupController()

    _ = try controller.uninstall()

    #expect(fixture.mutationLockWasHeld)
    #expect(FileManager.default.fileExists(atPath: fixture.mutationLockURL.path))
}

@Test
func keygenCreatesAnOwnerOnlyHexFileWithoutPrintingTheKey() throws {
    let fixture = try LifecycleFixture()
    let keyFile = fixture.root.appendingPathComponent("private-key")

    let output = try PairingController.generateKey(at: keyFile)
    let text = try String(contentsOf: keyFile, encoding: .utf8)
    let key = text.trimmingCharacters(in: .newlines)
    var metadata = stat()
    try #require(lstat(keyFile.path, &metadata) == 0)

    #expect(key.utf8.count == 64)
    #expect(key.utf8.allSatisfy { byte in
        (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 70) || (byte >= 97 && byte <= 102)
    })
    #expect(metadata.st_mode & 0o7777 == 0o600)
    #expect(metadata.st_nlink == 1)
    #expect(!output.contains(key))
}

@Test
func keygenRejectsAnExistingDestinationWithoutChangingIt() throws {
    let fixture = try LifecycleFixture()
    let keyFile = fixture.root.appendingPathComponent("private-key")
    let before = Data("existing\n".utf8)
    try before.write(to: keyFile)
    try #require(chmod(keyFile.path, 0o600) == 0)

    do {
        _ = try PairingController.generateKey(at: keyFile)
        Issue.record("keygen unexpectedly replaced an existing file")
    } catch {
        #expect(error.localizedDescription.contains("already exists"))
    }

    #expect(try Data(contentsOf: keyFile) == before)
}

@Test
func pairCreatesTheFirstReceiverEntryAndWorksOffline() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.lsofStatus = 0
    let keyFile = fixture.root.appendingPathComponent("private-key")
    try fixture.writeKey(keyFile)
    let controller = try fixture.pairingController()

    let output = try controller.pair(direction: .west, host: "peer.example", keyFile: keyFile)
    let peer = try Peer.load(direction: .west, from: fixture.paths, owner: getuid())

    #expect(peer?.host == "peer.example")
    #expect(peer?.keyHex == lifecycleKey)
    #expect(FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
    #expect(fixture.centerJobOutput != nil)
    #expect(output.contains("east"))
    #expect(output.contains("local.example"))
    #expect(!output.contains(lifecycleKey))
}

@Test
func pairReportsSavedMappingWhenFirstLoginEntryCreationFails() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.lsofStatus = 0
    let launchAgents = fixture.paths.centerPlist.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: launchAgents, withIntermediateDirectories: true)
    try #require(chmod(launchAgents.path, 0o500) == 0)
    defer { _ = chmod(launchAgents.path, 0o700) }
    let keyFile = fixture.root.appendingPathComponent("private-key")
    try fixture.writeKey(keyFile)
    let controller = try fixture.pairingController()

    do {
        _ = try controller.pair(direction: .west, host: "peer.example", keyFile: keyFile)
        Issue.record("pair unexpectedly succeeded without creating the receiver login entry")
    } catch {
        #expect(error.localizedDescription.contains("saved the west pairing"))
        #expect(error.localizedDescription.contains("universal-control install"))
        #expect(!error.localizedDescription.contains("no changes were made"))
    }

    let peer = try Peer.load(direction: .west, from: fixture.paths, owner: getuid())
    #expect(peer?.host == "peer.example")
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.centerPlist.path))
}

@Test
func pairRejectsAFifoKeyFileWithoutBlocking() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    let keyFile = fixture.root.appendingPathComponent("private-key")
    try #require(mkfifo(keyFile.path, 0o600) == 0)
    try #require(chmod(keyFile.path, 0o600) == 0)
    let controller = try fixture.pairingController()

    do {
        _ = try controller.pair(direction: .west, host: "peer.example", keyFile: keyFile)
        Issue.record("pair unexpectedly accepted a FIFO key file")
    } catch {
        #expect(error.localizedDescription.contains("key file is unsafe"))
    }
    let peer = try Peer.load(direction: .west, from: fixture.paths, owner: getuid())
    #expect(peer == nil)
}

@Test
func pairingKeepsTheMutationLockThroughReceiverReload() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.lsofStatus = 0
    fixture.probeMutationLock = true
    let keyFile = fixture.root.appendingPathComponent("private-key")
    try fixture.writeKey(keyFile)

    _ = try fixture.pairingController().pair(direction: .west, host: "peer.example", keyFile: keyFile)

    #expect(fixture.mutationLockWasHeld)
}

@Test
func lifecycleMutationLockDoesNotDependOnRuntimeDirectoryPresence() throws {
    let fixture = try LifecycleFixture()
    let installed = try LifecycleInventory(paths: fixture.paths, commands: fixture.commands()).mutationLockURL
    try FileManager.default.removeItem(at: fixture.paths.runtimeDirectory)
    let absent = try LifecycleInventory(paths: fixture.paths, commands: fixture.commands()).mutationLockURL

    #expect(installed == absent)
}

@Test
func mutationLockRejectsUnsafeFileMetadata() throws {
    let fixture = try LifecycleFixture()
    let target = fixture.root.appendingPathComponent("lock-target")
    try Data().write(to: target)
    try #require(symlink(target.path, fixture.mutationLockURL.path) == 0)

    do {
        _ = try MutationLock(url: fixture.mutationLockURL)
        Issue.record("mutation lock unexpectedly followed a symlink")
    } catch {
        #expect(error.localizedDescription.contains("could not lock"))
    }
}

@Test
func mutationLockRejectsMultiplyLinkedFiles() throws {
    let fixture = try LifecycleFixture()
    try Data().write(to: fixture.mutationLockURL)
    let linked = fixture.root.appendingPathComponent("lock-linked")
    try #require(link(fixture.mutationLockURL.path, linked.path) == 0)

    do {
        _ = try MutationLock(url: fixture.mutationLockURL)
        Issue.record("mutation lock unexpectedly accepted multiple links")
    } catch {
        #expect(error.localizedDescription.contains("could not lock"))
    }
}

@Test
func pairAcceptsAHiddenKeyInputWithoutPrintingIt() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.lsofStatus = 0
    let controller = try fixture.pairingController(keyInput: lifecycleKey)

    let output = try controller.pair(direction: .east, host: "peer.example", keyFile: nil)

    #expect(output.contains("west"))
    #expect(!output.contains(lifecycleKey))
    let peer = try Peer.load(direction: .east, from: fixture.paths, owner: getuid())
    #expect(peer != nil)
}

@Test
func pairDeclinedReplacementPreservesTheExistingMappingAndService() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west)
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let before = try Data(contentsOf: fixture.paths.peerURL(for: .west))
    let keyFile = fixture.root.appendingPathComponent("new-key")
    try fixture.writeKey(keyFile, key: String(repeating: "a", count: 64))
    let controller = try fixture.pairingController(confirmation: false)

    do {
        _ = try controller.pair(direction: .west, host: "new.example", keyFile: keyFile)
        Issue.record("pair unexpectedly replaced a declined mapping")
    } catch {
        #expect(error.localizedDescription.contains("declined"))
    }

    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .west)) == before)
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func pairRejectsAKeyAlreadyUsedByTheOtherEdgeBeforeStoppingTheReceiver() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west)
    try fixture.writePeer(.east, key: String(lifecycleKey.dropLast()) + "0")
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    let keyFile = fixture.root.appendingPathComponent("shared-key")
    try fixture.writeKey(keyFile)
    let before = try Data(contentsOf: fixture.paths.peerURL(for: .east))
    let controller = try fixture.pairingController()

    do {
        _ = try controller.pair(direction: .east, host: "new.example", keyFile: keyFile)
        Issue.record("pair unexpectedly reused a key across edges")
    } catch {
        #expect(error.localizedDescription.contains("already used by the other edge"))
    }

    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .east)) == before)
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func pairKeepsTheNewMappingWhenReceiverReloadFails() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.lsofStatus = 2
    let keyFile = fixture.root.appendingPathComponent("private-key")
    try fixture.writeKey(keyFile)
    let controller = try fixture.pairingController()

    do {
        _ = try controller.pair(direction: .west, host: "peer.example", keyFile: keyFile)
        Issue.record("pair unexpectedly succeeded with a failed listener check")
    } catch {
        #expect(error.localizedDescription.contains("saved the west pairing"))
        #expect(error.localizedDescription.contains("restart receiver"))
        #expect(!error.localizedDescription.contains(lifecycleKey))
    }

    let peer = try Peer.load(direction: .west, from: fixture.paths, owner: getuid())
    #expect(peer != nil)
}

@Test
func pairReplacementReloadsTheReceiverWithTheNewKey() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west)
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    fixture.lsofStatus = 0
    let newKey = String(repeating: "a", count: 64)
    let keyFile = fixture.root.appendingPathComponent("new-key")
    try fixture.writeKey(keyFile, key: newKey)
    let controller = try fixture.pairingController()

    let output = try controller.pair(direction: .west, host: "new.example", keyFile: keyFile)
    let peer = try Peer.load(direction: .west, from: fixture.paths, owner: getuid())
    let serviceOperations = fixture.events.filter { $0.contains(" bootout ") || $0.contains(" bootstrap ") }

    #expect(peer?.host == "new.example")
    #expect(peer?.keyHex == String(repeating: "aa", count: 32))
    #expect(output.contains("Paired west locally"))
    #expect(!output.contains(newKey))
    #expect(serviceOperations == [
        "/fake/launchctl bootout gui/\(getuid())/local.universal-control.receiver",
        "/fake/launchctl bootstrap gui/\(getuid()) \(fixture.paths.centerPlist.path)",
    ])
}

@Test
func pairRejectsAForeignReceiverBeforeSavingTheNewMapping() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    fixture.centerJobOutput = "program = /foreign/receiver\narguments = {\n/foreign/receiver\nlisten\n}\npid = 4321\n"
    let keyFile = fixture.root.appendingPathComponent("private-key")
    try fixture.writeKey(keyFile)
    let controller = try fixture.pairingController()

    do {
        _ = try controller.pair(direction: .west, host: "peer.example", keyFile: keyFile)
        Issue.record("pair unexpectedly accepted a foreign receiver")
    } catch {
        #expect(error.localizedDescription.contains("foreign target"))
    }

    let peer = try Peer.load(direction: .west, from: fixture.paths, owner: getuid())
    #expect(peer == nil)
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func swapMovesTheOnlyWestPeerToTheEastEdge() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west, host: "west.example")
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    fixture.lsofStatus = 0
    let before = try Data(contentsOf: fixture.paths.peerURL(for: .west))

    let output = try fixture.swapController().perform()
    let west = try Peer.load(direction: .west, from: fixture.paths, owner: getuid())
    let east = try Peer.load(direction: .east, from: fixture.paths, owner: getuid())

    #expect(west == nil)
    #expect(east?.host == "west.example")
    #expect(east?.serialized == before)
    #expect(output.contains("reciprocal"))
    #expect(fixture.events.contains { $0.contains(" bootout ") })
}

@Test
func swapExchangesTwoPeersAndSwappingAgainRestoresThem() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west, host: "west.example", key: lifecycleKey)
    try fixture.writePeer(.east, host: "east.example", key: String(lifecycleKey.dropLast()) + "0")
    try fixture.installCenterPlist()
    fixture.centerJobOutput = "program = \(fixture.paths.centerBinary.path)\narguments = {\n\(fixture.paths.centerBinary.path)\nlisten\n}\npid = 4321\n"
    fixture.lsofStatus = 0
    let beforeWest = try Data(contentsOf: fixture.paths.peerURL(for: .west))
    let beforeEast = try Data(contentsOf: fixture.paths.peerURL(for: .east))
    let controller = try fixture.swapController()

    _ = try controller.perform()
    let swappedWest = try Data(contentsOf: fixture.paths.peerURL(for: .west))
    let swappedEast = try Data(contentsOf: fixture.paths.peerURL(for: .east))
    _ = try controller.perform()

    #expect(swappedWest == beforeEast)
    #expect(swappedEast == beforeWest)
    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .west)) == beforeWest)
    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .east)) == beforeEast)
}

@Test
func swapRejectsAnUnsafePeerBeforeChangingEitherEdge() throws {
    let fixture = try LifecycleFixture()
    try fixture.installCenter()
    try fixture.writePeer(.west, mode: 0o644)
    let before = try Data(contentsOf: fixture.paths.peerURL(for: .west))

    do {
        _ = try fixture.swapController().perform()
        Issue.record("swap unexpectedly accepted an unsafe peer")
    } catch {
        #expect(error.localizedDescription.contains("unsafe"))
    }

    #expect(try Data(contentsOf: fixture.paths.peerURL(for: .west)) == before)
    #expect(!FileManager.default.fileExists(atPath: fixture.paths.peerURL(for: .east).path))
    #expect(!fixture.events.contains { $0.contains(" bootout ") })
}
