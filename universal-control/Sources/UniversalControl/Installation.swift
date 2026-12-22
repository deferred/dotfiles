import Darwin
import Foundation
import UniversalControlCore

struct ReleaseArtifacts {
    let executable: URL
    let root: URL
    let handoff: URL
    let receiverArchive: URL

    static func currentExecutableURL(fallback: URL) -> URL {
        var size = UInt32(PATH_MAX)
        while size > 0 {
            let capacity = size
            var buffer = [CChar](repeating: 0, count: Int(size))
            let result = buffer.withUnsafeMutableBufferPointer { pointer in
                _NSGetExecutablePath(pointer.baseAddress, &size)
            }
            if result == 0 {
                let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self))
            }
            if size <= capacity { break }
        }
        return fallback
    }

    init(executableURL: URL) {
        let path = executableURL.path
        let absolutePath = path.hasPrefix("/")
            ? path
            : URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(path).path
        let absolute = URL(fileURLWithPath: absolutePath)
        executable = absolute.resolvingSymlinksInPath().standardizedFileURL
        root = executable.deletingLastPathComponent().standardizedFileURL
        handoff = root.appendingPathComponent("universal-control-handoff")
        receiverArchive = root.appendingPathComponent("universal-control-receiver.app.zip")
    }

    init(root: URL) {
        let directory = root.standardizedFileURL
        executable = directory.appendingPathComponent("universal-control")
        self.root = directory
        handoff = directory.appendingPathComponent("universal-control-handoff")
        receiverArchive = directory.appendingPathComponent("universal-control-receiver.app.zip")
    }
}

enum InstallError: Error, LocalizedError {
    case notLoginUser
    case loginDomainUnavailable
    case missingRelease(String)
    case invalidRelease(String)
    case unsafe(String)
    case foreignJob(String)
    case unknownJob(String)
    case authorizationDenied
    case commandFailed(String)
    case notReady(String)
    case listenerOwner(String)
    case listenerExecutable(String)
    case notStopped(String)

    var errorDescription: String? {
        switch self {
        case .notLoginUser:
            "run this command as the Mac login user without sudo"
        case .loginDomainUnavailable:
            "the Mac login launchd domain is unavailable"
        case .missingRelease(let name):
            "the release file is missing: \(name)"
        case .invalidRelease(let name):
            "the release file is unsafe: \(name)"
        case .unsafe(let resource):
            "the \(resource) is unsafe; no changes were made"
        case .foreignJob(let component):
            "the \(component) launchd job has a foreign target; no changes were made"
        case .unknownJob(let component):
            "the \(component) launchd job state is unknown; no changes were made"
        case .authorizationDenied:
            "system authorization was denied; no changes were made"
        case .commandFailed(let operation):
            "could not complete the \(operation) operation"
        case .notReady("handoff"):
            "the handoff service did not become ready; check that the Karabiner virtual HID driver is installed and active"
        case .notReady(let component):
            "the \(component) service did not become ready"
        case .listenerOwner(let component):
            "the \(component) listener has the wrong owner"
        case .listenerExecutable(let component):
            "the \(component) listener has the wrong executable"
        case .notStopped(let component):
            "the \(component) service did not stop correctly"
        }
    }
}

struct InstallController {
    let inventory: LifecycleInventory
    let release: ReleaseArtifacts
    private let systemOwner: uid_t

    private let ditto = "/usr/bin/ditto"
    private let codesign = "/usr/bin/codesign"
    private let install = "/usr/bin/install"
    private let mkdir = "/bin/mkdir"
    private let trash = "/usr/bin/trash"

    init(inventory: LifecycleInventory, release: ReleaseArtifacts, systemOwner: uid_t = 0) {
        self.inventory = inventory
        self.release = release
        self.systemOwner = systemOwner
    }

    func perform() throws -> String {
        try validateUser()
        try validateRelease()
        guard inventory.commands.run(inventory.commands.launchctl, ["print", inventory.centerDomain]).succeeded else {
            throw InstallError.loginDomainUnavailable
        }

        let lock = try MutationLock(url: inventory.mutationLockURL)
        return try withExtendedLifetime(lock) {
            try performLocked()
        }
    }

    private func performLocked() throws -> String {
        try validateExistingPaths()
        let receiverJob = try installedReceiverJob()
        let stage = try makeStage()
        defer { _ = inventory.commands.run(trash, [stage.path]) }

        let stagedApp = try extractAndVerifyApp(into: stage)
        let validPeers = try validPeers(using: stagedApp)
        let centerPlist = try writePlist(RuntimePaths.centerPlistData(executable: inventory.paths.centerBinary.path),
                                        to: stage, name: inventory.paths.centerPlist.lastPathComponent)
        let handoffPlist = try writePlist(handoffPlistData(), to: stage, name: inventory.paths.handoffPlist.lastPathComponent)
        guard inventory.commands.authorize().succeeded else {
            throw InstallError.authorizationDenied
        }
        let receiver = try inspectJob(receiverJob)
        let handoff = try inspectJob(handoffJob)
        try stop(receiver, job: receiverJob)
        try stop(handoff, job: handoffJob)
        try installUserFiles(stagedApp: stagedApp, centerPlist: centerPlist)
        try installSystemFiles(handoffPlist: handoffPlist)
        try startHandoff()

        if validPeers.isEmpty {
            try retireCenterPlist()
            return "Universal Control installed. Receiver service inactive: no valid peers are configured."
        }

        try startCenter(centerPlist: centerPlist)
        return "Universal Control installed. Handoff and receiver services are ready."
    }

    private func validateUser() throws {
        guard getuid() != 0, geteuid() != 0, getuid() == inventory.consoleUID else {
            throw InstallError.notLoginUser
        }
    }

    private func validateRelease() throws {
        guard FileMetadata.exists(at: release.executable) else {
            throw InstallError.missingRelease("universal-control")
        }
        guard FileMetadata.isExecutable(at: release.executable) else {
            throw InstallError.invalidRelease("universal-control")
        }
        guard FileMetadata.exists(at: release.handoff) else {
            throw InstallError.missingRelease("universal-control-handoff")
        }
        guard FileMetadata.isExecutable(at: release.handoff) else {
            throw InstallError.invalidRelease("universal-control-handoff")
        }
        guard FileMetadata.exists(at: release.receiverArchive) else {
            throw InstallError.missingRelease(release.receiverArchive.lastPathComponent)
        }
        guard FileMetadata.isRegular(at: release.receiverArchive) else {
            throw InstallError.invalidRelease(release.receiverArchive.lastPathComponent)
        }
    }

    private func validateExistingPaths() throws {
        try validateUserPath(inventory.paths.runtimeDirectory, type: S_IFDIR, name: "Universal Control runtime directory")
        try validateUserPath(inventory.paths.centerApp, type: S_IFDIR, name: "receiver app")
        let contents = inventory.paths.centerApp.appendingPathComponent("Contents")
        try validateUserPath(contents, type: S_IFDIR, name: "receiver app contents")
        try validateUserPath(
            contents.appendingPathComponent("MacOS"),
            type: S_IFDIR,
            name: "receiver executable directory"
        )
        try validateUserPath(
            inventory.paths.centerBinary,
            type: S_IFREG,
            name: "receiver executable",
            executable: true
        )
        try validateUserPath(inventory.paths.centerPlist, type: S_IFREG, name: "receiver launch agent plist")
        try validateUserPath(inventory.paths.handoffClient, type: S_IFREG, name: "handoff client")

        try validateSystemPath(inventory.paths.handoffHelper, type: S_IFREG, name: "handoff helper")
        try validateSystemPath(inventory.paths.handoffPlist, type: S_IFREG, name: "handoff launch daemon plist")
        try validateSystemPath(
            inventory.paths.handoffSocket,
            type: S_IFSOCK,
            name: "handoff socket",
            expectedOwner: inventory.consoleUID
        )

        for direction in PeerDirection.allCases {
            do {
                _ = try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID)
            } catch {
                throw InstallError.unsafe("\(direction.rawValue) pairing")
            }
        }

        if FileMetadata.exists(at: inventory.paths.handoffPlist) {
            guard LaunchAgentPlist.matchesHandoff(
                inventory.paths.handoffPlist,
                helper: inventory.paths.handoffHelper.path,
                uid: inventory.consoleUID
            ) else {
                throw InstallError.unsafe("handoff launch daemon plist")
            }
        }
    }

    private func makeStage() throws -> URL {
        let stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("universal-control-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        return stage
    }

    private func extractAndVerifyApp(into stage: URL) throws -> URL {
        let result = inventory.commands.run(ditto, ["-x", "-k", release.receiverArchive.path, stage.path])
        guard result.succeeded else { throw InstallError.commandFailed("release extraction") }
        let app = stage.appendingPathComponent(inventory.paths.centerApp.lastPathComponent)
        try verifyReceiverApp(at: app)
        return app
    }

    private func validPeers(using stagedApp: URL) throws -> [PeerDirection] {
        let executable = stagedApp.appendingPathComponent("Contents/MacOS/\(RuntimePaths.receiverExecutable)")
        var directions = [PeerDirection]()
        for direction in PeerDirection.allCases {
            guard try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID) != nil else {
                continue
            }
            let result = inventory.commands.run(executable.path, ["validate", direction.rawValue])
            if result.succeeded {
                directions.append(direction)
            } else if result.status != 1 {
                throw InstallError.commandFailed("\(direction.rawValue) pairing validation")
            }
        }
        return directions
    }

    private func handoffPlistData() throws -> Data {
        let plist: [String: Any] = [
            "Label": RuntimePaths.handoffLabel,
            "ProgramArguments": [inventory.paths.handoffHelper.path, "serve", String(inventory.consoleUID)],
            "KeepAlive": true,
            "ProcessType": "Interactive",
            "Sockets": [
                "Control": [
                    "SockPathName": "/var/run/\(RuntimePaths.handoffLabel).sock",
                    "SockPathOwner": Int(inventory.consoleUID),
                    "SockPathMode": 384,
                ],
            ],
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    private func writePlist(_ data: Data, to stage: URL, name: String) throws -> URL {
        let url = stage.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func installUserFiles(stagedApp: URL, centerPlist: URL) throws {
        try FileManager.default.createDirectory(at: inventory.paths.runtimeDirectory, withIntermediateDirectories: true)
        guard chmod(inventory.paths.runtimeDirectory.path, 0o700) == 0 else {
            throw InstallError.commandFailed("runtime directory permissions")
        }
        try FileManager.default.createDirectory(at: inventory.paths.centerPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try run(inventory.commands.run(install, ["-m", "0700", release.handoff.path, inventory.paths.handoffClient.path]), operation: "handoff client installation")
        try installReceiverApp(stagedApp: stagedApp)
        if FileMetadata.exists(at: inventory.paths.centerPlist) {
            try run(inventory.commands.run(install, ["-m", "0600", centerPlist.path, inventory.paths.centerPlist.path]), operation: "receiver plist installation")
        }
    }

    private func installReceiverApp(stagedApp: URL) throws {
        let parent = inventory.paths.centerApp.deletingLastPathComponent()
        let candidate = parent.appendingPathComponent(".universal-control-receiver-\(UUID().uuidString).app")
        let backup = parent.appendingPathComponent(".universal-control-receiver-backup-\(UUID().uuidString).app")
        var existingMoved = false
        var installedNew = false

        do {
            try run(inventory.commands.run(ditto, [stagedApp.path, candidate.path]), operation: "receiver staging")
            try verifyReceiverApp(at: candidate)
            if FileMetadata.exists(at: inventory.paths.centerApp) {
                try FileManager.default.moveItem(at: inventory.paths.centerApp, to: backup)
                existingMoved = true
            }
            try FileManager.default.moveItem(at: candidate, to: inventory.paths.centerApp)
            installedNew = true
            try verifyReceiverApp(at: inventory.paths.centerApp)
            if existingMoved {
                try run(inventory.commands.run(trash, [backup.path]), operation: "receiver backup removal")
            }
        } catch {
            let failure = error
            if installedNew, FileMetadata.exists(at: inventory.paths.centerApp) {
                try? FileManager.default.moveItem(at: inventory.paths.centerApp, to: candidate)
            }
            if existingMoved, FileMetadata.exists(at: backup) {
                try? FileManager.default.moveItem(at: backup, to: inventory.paths.centerApp)
            }
            if FileMetadata.exists(at: candidate) {
                _ = inventory.commands.run(trash, [candidate.path])
            }
            throw failure
        }
    }

    private func verifyReceiverApp(at app: URL) throws {
        guard FileMetadata.isDirectory(at: app),
              FileMetadata.isExecutable(at: app.appendingPathComponent("Contents/MacOS/\(RuntimePaths.receiverExecutable)"))
        else {
            throw InstallError.invalidRelease(app.lastPathComponent)
        }
        let verification = inventory.commands.run(codesign, ["--verify", "--strict", app.path])
        guard verification.succeeded else { throw InstallError.invalidRelease("\(app.lastPathComponent) signature") }
    }

    private func installSystemFiles(handoffPlist: URL) throws {
        try run(inventory.commands.runAsRoot(mkdir, ["-p", inventory.paths.handoffHelper.deletingLastPathComponent().path]), operation: "handoff directory creation")
        try run(inventory.commands.runAsRoot(mkdir, ["-p", inventory.paths.handoffPlist.deletingLastPathComponent().path]), operation: "launch daemon directory creation")
        try run(inventory.commands.runAsRoot(install, ["-o", "root", "-g", "wheel", "-m", "0755", release.handoff.path, inventory.paths.handoffHelper.path]), operation: "handoff helper installation")
        try run(inventory.commands.runAsRoot(install, ["-o", "root", "-g", "wheel", "-m", "0644", handoffPlist.path, inventory.paths.handoffPlist.path]), operation: "handoff plist installation")
    }

    private struct Job {
        let component: ServiceComponent
        let name: String
        let executable: URL
    }

    private func installedReceiverJob() throws -> Job {
        let paths = inventory.paths
        let previous = paths.centerApp.appendingPathComponent("Contents/MacOS/universal-control-receiver")
        try validateUserPath(previous, type: S_IFREG, name: "previous receiver executable", executable: true)
        guard FileMetadata.exists(at: paths.centerPlist) else {
            return Job(component: .receiver, name: inventory.centerJob, executable: paths.centerBinary)
        }
        guard let plist = LaunchAgentPlist.dictionary(at: paths.centerPlist),
              let executable = [paths.centerBinary, previous].first(where: {
                  LaunchAgentPlist.matches(plist, label: RuntimePaths.receiverLabel, arguments: [$0.path, "listen"])
              }) else {
            throw InstallError.unsafe("receiver launch agent plist")
        }
        return Job(component: .receiver, name: inventory.centerJob, executable: executable)
    }

    private var handoffJob: Job {
        Job(component: .handoff, name: inventory.handoffJob, executable: inventory.paths.handoffHelper)
    }

    private func inspectJob(_ job: Job) throws -> JobState {
        let name = job.name
        let result = job.component == .handoff
            ? inventory.commands.runAsRoot(inventory.commands.launchctl, ["print", name])
            : inventory.commands.run(inventory.commands.launchctl, ["print", name])
        let state = JobState(result, name: name)
        if case .unknown = state { throw InstallError.unknownJob(job.component.rawValue) }
        if case .loaded(let output) = state {
            let arguments = job.component == .receiver ? ["listen"] : ["serve", String(inventory.consoleUID)]
            guard LaunchdJob(output: output)?.matches(executable: job.executable.path, arguments: arguments) == true else {
                throw InstallError.foreignJob(job.component.rawValue)
            }
        }
        return state
    }

    private func stop(_ state: JobState, job: Job) throws {
        guard case .loaded = state else { return }
        guard case .loaded(let output) = try inspectJob(job) else { return }
        let processID = LaunchdJob(output: output)?.pid
        let result = job.component == .receiver
            ? inventory.commands.run(inventory.commands.launchctl, ["bootout", job.name])
            : inventory.commands.runAsRoot(inventory.commands.launchctl, ["bootout", job.name])
        try run(result, operation: "\(job.component.rawValue) stop")
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            let current = try inspectJob(job)
            if case .missing = current {
                if let processID, inventory.commands.processIsAlive(processID) {
                    Thread.sleep(forTimeInterval: 0.05)
                } else {
                    return
                }
            } else {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        throw InstallError.notStopped(job.component.rawValue)
    }

    private func startHandoff() throws {
        try run(
            inventory.commands.runAsRoot(inventory.commands.launchctl, ["enable", inventory.handoffJob]),
            operation: "handoff enable"
        )
        let result = inventory.commands.runAsRoot(
            inventory.commands.launchctl,
            ["bootstrap", "system", inventory.paths.handoffPlist.path]
        )
        try run(result, operation: "handoff bootstrap")
        let loaded = try waitForLoaded(handoffJob)

        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if inventory.commands.run(inventory.paths.handoffClient.path, ["ready"]).succeeded {
                do {
                    try verifySocket()
                    return
                } catch {
                    try? stop(.loaded(loaded), job: handoffJob)
                    throw error
                }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        try? stop(.loaded(loaded), job: handoffJob)
        throw InstallError.notReady("handoff")
    }

    private func startCenter(centerPlist: URL) throws {
        try run(inventory.commands.run(install, ["-m", "0600", centerPlist.path, inventory.paths.centerPlist.path]), operation: "receiver plist installation")
        try run(
            inventory.commands.run(inventory.commands.launchctl, ["enable", inventory.centerJob]),
            operation: "receiver enable"
        )
        let result = inventory.commands.run(
            inventory.commands.launchctl,
            ["bootstrap", inventory.centerDomain, inventory.paths.centerPlist.path]
        )
        try run(result, operation: "receiver bootstrap")
        try waitForReceiver()
    }

    private func retireCenterPlist() throws {
        guard FileMetadata.exists(at: inventory.paths.centerPlist) else { return }
        try run(inventory.commands.run(trash, [inventory.paths.centerPlist.path]), operation: "stale receiver plist removal")
        guard !FileMetadata.exists(at: inventory.paths.centerPlist) else {
            throw InstallError.commandFailed("stale receiver plist removal")
        }
    }

    private func waitForLoaded(_ job: Job) throws -> String {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            if case .loaded(let output) = try inspectJob(job) {
                return output
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw InstallError.notReady(job.component.rawValue)
    }

    private func waitForReceiver() throws {
        switch ReceiverReadiness.wait(inventory: inventory) {
        case .success:
            return
        case .failure(let failure):
            switch failure {
            case .notReady:
                throw InstallError.notReady("receiver")
            case .foreignJob:
                throw InstallError.foreignJob("receiver")
            case .unknownJob:
                throw InstallError.unknownJob("receiver")
            case .listenerOwner:
                throw InstallError.listenerOwner("receiver")
            case .listenerExecutable, .inspectionFailed:
                throw InstallError.listenerExecutable("receiver")
            }
        }
    }

    private func verifySocket() throws {
        guard let socket = FileMetadata.at(inventory.paths.handoffSocket),
              socket.isSocket,
              socket.owner == inventory.consoleUID,
              socket.mode == 0o600
        else {
            throw InstallError.unsafe("handoff socket")
        }
    }

    private func run(_ result: CommandResult, operation: String) throws {
        guard result.succeeded else { throw InstallError.commandFailed(operation) }
    }

    private func validateUserPath(
        _ url: URL,
        type: mode_t,
        name: String,
        executable: Bool = false
    ) throws {
        guard PathSafety.hasSafeParentChain(
            for: url,
            home: inventory.paths.home,
            owner: inventory.consoleUID
        ) else {
            throw InstallError.unsafe("\(name) parent path")
        }
        guard let metadata = FileMetadata.at(url) else { return }
        guard metadata.type != S_IFLNK, metadata.type == type else {
            throw InstallError.unsafe(name)
        }
        if type == S_IFREG {
            guard metadata.isSafeManagedFile(owner: inventory.consoleUID, executable: executable) else {
                throw InstallError.unsafe(name)
            }
        } else if metadata.owner != inventory.consoleUID {
            throw InstallError.unsafe("\(name) owner")
        }
    }

    private func validateSystemPath(
        _ url: URL,
        type: mode_t,
        name: String,
        expectedOwner: uid_t? = nil
    ) throws {
        guard PathSafety.hasSafeParentChain(
            for: url,
            home: inventory.paths.home,
            owner: inventory.consoleUID
        ) else {
            throw InstallError.unsafe("\(name) parent path")
        }
        guard let metadata = FileMetadata.at(url) else { return }
        guard metadata.type != S_IFLNK, metadata.type == type else {
            throw InstallError.unsafe(name)
        }
        let owner = expectedOwner ?? systemOwner
        if type == S_IFREG {
            guard metadata.owner == owner else {
                throw InstallError.unsafe("\(name) owner")
            }
            guard metadata.isSafeManagedFile(owner: owner) else {
                throw InstallError.unsafe(name)
            }
        } else {
            guard metadata.owner == owner, metadata.links == 1, metadata.mode == 0o600 else {
                throw InstallError.unsafe(name)
            }
        }
    }
}
