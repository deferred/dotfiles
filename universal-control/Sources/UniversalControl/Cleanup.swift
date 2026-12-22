import Darwin
import Foundation
import UniversalControlCore

enum CleanupError: Error, LocalizedError {
    case notLoginUser
    case unsafe(String)
    case foreignJob(String)
    case unknownJob(String)
    case authorizationDenied
    case commandFailed(String)
    case listenerOwner(String)
    case listenerExecutable(String)
    case notStopped(String)
    case ambiguousPairings
    case invalidPairing(String)
    case validationFailed(String)
    case cleanupFailed(String)

    var errorDescription: String? {
        switch self {
        case .notLoginUser:
            "run cleanup as the Mac login user without sudo"
        case .unsafe(let resource):
            "the \(resource) is unsafe; no changes were made"
        case .foreignJob(let component):
            "the \(component) launchd job has a foreign target; no changes were made"
        case .unknownJob(let component):
            "the \(component) launchd job state is unknown; no changes were made"
        case .authorizationDenied:
            "sudo authorization was denied; no changes were made"
        case .commandFailed(let operation):
            "could not complete the \(operation) operation"
        case .listenerOwner(let component):
            "the \(component) listener has the wrong owner"
        case .listenerExecutable(let component):
            "the \(component) listener has the wrong executable"
        case .notStopped(let component):
            "the \(component) service did not stop correctly"
        case .ambiguousPairings:
            "west and east share a pairing key; rotate the keys or use unpair all. No changes were made"
        case .invalidPairing(let direction):
            "the \(direction) pairing is invalid; no changes were made"
        case .validationFailed(let direction):
            "the \(direction) pairing failed receiver validation; no changes were made"
        case .cleanupFailed(let message):
            message
        }
    }
}

private struct CleanupUserState {
    let centerJob: JobState
}

private struct CleanupSystemState {
    let handoffJob: JobState
}

struct CleanupController {
    let inventory: LifecycleInventory
    private let systemOwner: uid_t

    private let trash = "/usr/bin/trash"

    init(inventory: LifecycleInventory, systemOwner: uid_t = 0) {
        self.inventory = inventory
        self.systemOwner = systemOwner
    }

    func unpair(_ target: PeerSelection) throws -> String {
        try validateUser()
        _ = try preflightUser()
        let lock = try MutationLock(url: lockURL())
        return try withExtendedLifetime(lock) {
            try unpairLocked(target)
        }
    }

    func uninstall() throws -> String {
        try validateUser()
        _ = try preflightUser()
        let lock = try MutationLock(url: lockURL())
        return try withExtendedLifetime(lock) {
            try uninstallLocked()
        }
    }

    private func unpairLocked(_ target: PeerSelection) throws -> String {
        let user = try preflightUser()

        let remaining = try remainingPeer(after: target)
        try stopCenter(user.centerJob)
        for direction in directions(for: target) {
            try clearAndTrashPeer(direction)
        }
        return try reconcileCenter(remaining)
    }

    private func uninstallLocked() throws -> String {
        let user = try preflightUser()
        guard inventory.commands.authorize().succeeded else {
            throw CleanupError.authorizationDenied
        }
        let system = try preflightSystem()

        try stopCenter(user.centerJob)
        try stopHandoff(system.handoffJob)
        try clearUninstallKeys()

        var failures = [String]()
        trashUserResource(inventory.paths.centerBinary, label: "the receiver executable", failures: &failures)
        if !FileMetadata.exists(at: inventory.paths.centerBinary) {
            trashUserResource(inventory.paths.centerApp, label: "the receiver app", failures: &failures)
        } else {
            failures.append("the receiver app remains because its executable could not be removed")
        }
        trashUserResource(inventory.paths.handoffClient, label: "the handoff client", failures: &failures)
        trashUserResource(inventory.paths.peerURL(for: .west), label: "the west pairing", failures: &failures)
        trashUserResource(inventory.paths.peerURL(for: .east), label: "the east pairing", failures: &failures)
        trashUserResource(inventory.paths.centerPlist, label: "the receiver launch agent plist", failures: &failures)
        trashSystemResource(inventory.paths.handoffPlist, label: "the handoff launch daemon plist", failures: &failures)
        trashSystemResource(inventory.paths.handoffHelper, label: "the privileged handoff helper", failures: &failures)
        trashSystemResource(inventory.paths.handoffSocket, label: "the handoff socket", failures: &failures)
        trashEmptyRuntimeDirectory(failures: &failures)
        checkLeftovers(failures: &failures)

        guard failures.isEmpty else {
            throw CleanupError.cleanupFailed(failures.joined(separator: "; "))
        }
        return "Universal Control helpers uninstalled."
    }

    private func preflightUser() throws -> CleanupUserState {
        try validateUserPath(inventory.paths.runtimeDirectory, type: S_IFDIR, name: "Universal Control runtime directory")
        try validateUserPath(inventory.paths.centerApp, type: S_IFDIR, name: "receiver app")
        try validateUserPath(
            inventory.paths.centerBinary,
            type: S_IFREG,
            name: "receiver executable",
            executable: true
        )
        try validateUserPath(inventory.paths.handoffClient, type: S_IFREG, name: "handoff client", executable: true)
        try validateUserPath(inventory.paths.centerPlist, type: S_IFREG, name: "receiver launch agent plist")
        for direction in PeerDirection.allCases {
            try validateUserPath(
                inventory.paths.peerURL(for: direction),
                type: S_IFREG,
                name: "\(direction.rawValue) pairing",
                key: true
            )
        }

        let centerJob = try inspectJob(inventory.centerJob, component: "receiver", system: false)
        if FileMetadata.exists(at: inventory.paths.centerPlist),
           !LaunchAgentPlist.matches(
               inventory.paths.centerPlist,
               label: RuntimePaths.receiverLabel,
               arguments: [inventory.paths.centerBinary.path, "listen"]
           ) {
            throw CleanupError.foreignJob("receiver launch agent plist")
        }
        return CleanupUserState(centerJob: centerJob)
    }

    private func preflightSystem() throws -> CleanupSystemState {
        try validateSystemPath(inventory.paths.handoffHelper, type: S_IFREG, name: "privileged handoff helper")
        try validateSystemPath(inventory.paths.handoffPlist, type: S_IFREG, name: "handoff launch daemon plist")
        try validateSystemPath(inventory.paths.handoffSocket, type: S_IFSOCK, name: "handoff socket", socket: true)

        let handoffJob = try inspectJob(inventory.handoffJob, component: "handoff", system: true)
        if FileMetadata.exists(at: inventory.paths.handoffPlist),
           !LaunchAgentPlist.matchesHandoff(
               inventory.paths.handoffPlist,
               helper: inventory.paths.handoffHelper.path,
               uid: inventory.consoleUID
           ) {
            throw CleanupError.foreignJob("handoff launch daemon plist")
        }
        return CleanupSystemState(handoffJob: handoffJob)
    }

    private func validateUser() throws {
        guard getuid() != 0, geteuid() != 0, getuid() == inventory.consoleUID else {
            throw CleanupError.notLoginUser
        }
    }

    private func validateUserPath(
        _ url: URL,
        type: mode_t,
        name: String,
        executable: Bool = false,
        key: Bool = false
    ) throws {
        guard PathSafety.hasSafeParentChain(
            for: url,
            home: inventory.paths.home,
            owner: inventory.consoleUID
        ) else {
            throw CleanupError.unsafe("\(name) parent path")
        }
        guard let metadata = FileMetadata.at(url) else { return }
        guard metadata.type != S_IFLNK, metadata.type == type else {
            throw CleanupError.unsafe(name)
        }
        if type == S_IFREG {
            guard metadata.isSafeManagedFile(owner: inventory.consoleUID, executable: executable) else {
                throw CleanupError.unsafe(name)
            }
        } else if metadata.owner != inventory.consoleUID {
            throw CleanupError.unsafe("\(name) owner")
        }
        if key {
            guard metadata.mode == 0o600 else { throw CleanupError.unsafe("\(name) mode") }
            guard metadata.links == 1 else { throw CleanupError.unsafe("\(name) links") }
        }
    }

    private func validateSystemPath(
        _ url: URL,
        type: mode_t,
        name: String,
        socket: Bool = false
    ) throws {
        guard PathSafety.hasSafeParentChain(
            for: url,
            home: inventory.paths.home,
            owner: inventory.consoleUID
        ) else {
            throw CleanupError.unsafe("\(name) parent path")
        }
        guard let metadata = FileMetadata.at(url) else { return }
        guard metadata.type != S_IFLNK, metadata.type == type else {
            throw CleanupError.unsafe(name)
        }
        let expectedOwner = socket ? inventory.consoleUID : systemOwner
        if type == S_IFREG {
            guard metadata.isSafeManagedFile(owner: expectedOwner) else {
                throw CleanupError.unsafe(name)
            }
        } else {
            guard metadata.owner == expectedOwner, metadata.links == 1, metadata.mode == 0o600 else {
                throw CleanupError.unsafe(name)
            }
        }
    }

    private func remainingPeer(after target: PeerSelection) throws -> PeerDirection? {
        guard target != .all else { return nil }
        let selected = target == .west ? PeerDirection.west : .east
        let other = selected == .west ? PeerDirection.east : .west
        let selectedPeer = try isClearedPairing(selected) ? nil : loadPeer(selected)
        guard let remaining = try loadPeer(other) else { return nil }
        if selectedPeer?.key == remaining.key {
            throw CleanupError.ambiguousPairings
        }
        guard FileMetadata.exists(at: inventory.paths.centerPlist) else {
            throw CleanupError.unsafe("missing receiver launch agent plist")
        }
        guard FileMetadata.isExecutable(at: inventory.paths.centerBinary) else {
            throw CleanupError.commandFailed("receiver validation")
        }
        let result = inventory.commands.run(inventory.paths.centerBinary.path, ["validate", other.rawValue])
        guard result.succeeded else { throw CleanupError.validationFailed(other.rawValue) }
        return other
    }

    private func loadPeer(_ direction: PeerDirection) throws -> Peer? {
        do {
            return try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID)
        } catch {
            throw CleanupError.invalidPairing(direction.rawValue)
        }
    }

    private func clearAndTrashPeer(_ direction: PeerDirection) throws {
        let url = inventory.paths.peerURL(for: direction)
        guard FileMetadata.exists(at: url) else { return }
        try clearKeyFile(url, direction: direction.rawValue)
        guard moveToTrash(url, system: false) else {
            throw CleanupError.commandFailed("the \(direction.rawValue) pairing could not be moved to Trash")
        }
    }

    private func isClearedPairing(_ direction: PeerDirection) -> Bool {
        let url = inventory.paths.peerURL(for: direction)
        return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 0
    }

    private func clearUninstallKeys() throws {
        for direction in PeerDirection.allCases {
            let url = inventory.paths.peerURL(for: direction)
            guard FileMetadata.exists(at: url) else { continue }
            try clearKeyFile(url, direction: direction.rawValue)
        }
    }

    private func clearKeyFile(_ url: URL, direction: String) throws {
        let descriptor = open(url.path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            throw CleanupError.commandFailed("the \(direction) pairing could not be cleared")
        }
        defer { close(descriptor) }

        guard let metadata = FileMetadata.descriptor(descriptor),
              metadata.isPrivateRegularFile(owner: inventory.consoleUID)
        else {
            throw CleanupError.unsafe("\(direction) pairing")
        }
        guard ftruncate(descriptor, 0) == 0 else {
            throw CleanupError.commandFailed("the \(direction) pairing could not be cleared")
        }
    }

    private func reconcileCenter(_ remaining: PeerDirection?) throws -> String {
        guard let remaining else {
            if !moveToTrash(inventory.paths.centerPlist, system: false) {
                throw CleanupError.commandFailed("the receiver launch agent plist could not be retired")
            }
            return "No valid peer mappings remain. Receiver service inactive."
        }

        let result = inventory.commands.run(
            inventory.commands.launchctl,
            ["bootstrap", inventory.centerDomain, inventory.paths.centerPlist.path]
        )
        guard result.succeeded else {
            throw CleanupError.commandFailed("the receiver launch agent could not be restarted")
        }
        try waitForReceiver()
        return "Receiver service restarted for: \(remaining.rawValue)."
    }

    private func stopCenter(_ state: JobState) throws {
        guard case .loaded = state else { return }
        guard case .loaded(let output) = try inspectJob(inventory.centerJob, component: "receiver", system: false) else {
            return
        }
        let processID = LaunchdJob(output: output)?.pid
        let result = inventory.commands.run(inventory.commands.launchctl, ["bootout", inventory.centerJob])
        guard result.succeeded else {
            throw CleanupError.commandFailed("the receiver launch agent could not be stopped")
        }
        try waitForMissing(inventory.centerJob, component: "receiver", system: false, processID: processID)
    }

    private func stopHandoff(_ state: JobState) throws {
        guard case .loaded = state else { return }
        guard case .loaded(let output) = try inspectJob(inventory.handoffJob, component: "handoff", system: true) else {
            return
        }
        let processID = LaunchdJob(output: output)?.pid
        let result = inventory.commands.runAsRoot(inventory.commands.launchctl, ["bootout", inventory.handoffJob])
        guard result.succeeded else {
            throw CleanupError.commandFailed("the handoff launch daemon could not be stopped")
        }
        try waitForMissing(inventory.handoffJob, component: "handoff", system: true, processID: processID)
    }

    private func waitForMissing(_ job: String, component: String, system: Bool, processID: pid_t?) throws {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            switch try inspectJob(job, component: component, system: system) {
            case .missing:
                if let processID, inventory.commands.processIsAlive(processID) {
                    Thread.sleep(forTimeInterval: 0.05)
                } else {
                    return
                }
            case .unknown:
                throw CleanupError.unknownJob(component)
            case .loaded:
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        throw CleanupError.notStopped(component)
    }

    private func waitForReceiver() throws {
        switch ReceiverReadiness.wait(inventory: inventory) {
        case .success:
            return
        case .failure(let failure):
            throw readinessError(failure)
        }
    }

    private func readinessError(_ failure: ReceiverReadinessFailure) -> CleanupError {
        switch failure {
        case .notReady:
            .commandFailed("the restarted receiver did not listen on TCP 49372")
        case .foreignJob:
            .foreignJob("receiver")
        case .unknownJob:
            .unknownJob("receiver")
        case .listenerOwner:
            .listenerOwner("receiver")
        case .listenerExecutable:
            .listenerExecutable("receiver")
        case .inspectionFailed:
            .commandFailed("receiver listener inspection")
        }
    }

    private func inspectJob(_ name: String, component: String, system: Bool) throws -> JobState {
        let result = system
            ? inventory.commands.runAsRoot(inventory.commands.launchctl, ["print", name])
            : inventory.commands.run(inventory.commands.launchctl, ["print", name])
        let state = JobState(result, name: name)
        if case .unknown = state { throw CleanupError.unknownJob(component) }
        if case .loaded(let output) = state {
            let executable = component == "receiver"
                ? inventory.paths.centerBinary.path
                : inventory.paths.handoffHelper.path
            let arguments = component == "receiver"
                ? ["listen"]
                : ["serve", String(inventory.consoleUID)]
            guard LaunchdJob(output: output)?.matches(executable: executable, arguments: arguments) == true else {
                throw CleanupError.foreignJob(component)
            }
        }
        return state
    }

    private func trashUserResource(_ url: URL, label: String, failures: inout [String]) {
        guard FileMetadata.exists(at: url) else { return }
        if !moveToTrash(url, system: false) {
            failures.append("\(label) could not be moved to Trash")
        }
    }

    private func trashSystemResource(_ url: URL, label: String, failures: inout [String]) {
        guard FileMetadata.exists(at: url) else { return }
        if !moveToTrash(url, system: true) {
            failures.append("\(label) could not be moved to Trash")
        }
    }

    private func trashEmptyRuntimeDirectory(failures: inout [String]) {
        let runtime = inventory.paths.runtimeDirectory
        guard FileMetadata.isDirectory(at: runtime) else { return }
        do {
            guard try FileManager.default.contentsOfDirectory(at: runtime, includingPropertiesForKeys: nil).isEmpty else {
                return
            }
        } catch {
            failures.append("could not inspect the Universal Control runtime directory")
            return
        }
        if !moveToTrash(runtime, system: false) {
            failures.append("the Universal Control runtime directory could not be moved to Trash")
        }
    }

    private func checkLeftovers(failures: inout [String]) {
        let resources: [(URL, String)] = [
            (inventory.paths.centerApp, "receiver app"),
            (inventory.paths.centerBinary, "receiver executable"),
            (inventory.paths.handoffClient, "handoff client"),
            (inventory.paths.peerURL(for: .west), "west pairing"),
            (inventory.paths.peerURL(for: .east), "east pairing"),
            (inventory.paths.centerPlist, "receiver launch agent plist"),
            (inventory.paths.handoffPlist, "handoff launch daemon plist"),
            (inventory.paths.handoffHelper, "privileged handoff helper"),
            (inventory.paths.handoffSocket, "handoff socket"),
        ]
        for (url, label) in resources where FileMetadata.exists(at: url) {
            failures.append("leftover \(label) remains: \(url.path)")
        }

        for (job, component, system) in [
            (inventory.centerJob, "receiver", false),
            (inventory.handoffJob, "handoff", true),
        ] {
            do {
                switch try inspectJob(job, component: component, system: system) {
                case .missing: break
                case .loaded: failures.append("the \(component) job remains: \(job)")
                case .unknown: failures.append("could not verify removal of \(job)")
                }
            } catch {
                failures.append(error.localizedDescription)
            }
        }
    }

    private func moveToTrash(_ url: URL, system: Bool) -> Bool {
        guard FileMetadata.exists(at: url) else { return true }
        let result = system
            ? inventory.commands.runAsRoot(trash, [url.path])
            : inventory.commands.run(trash, [url.path])
        return result.succeeded && !FileMetadata.exists(at: url)
    }

    private func directions(for target: PeerSelection) -> [PeerDirection] {
        switch target {
        case .west: [.west]
        case .east: [.east]
        case .all: PeerDirection.allCases
        }
    }

    private func lockURL() -> URL {
        inventory.mutationLockURL
    }

}
