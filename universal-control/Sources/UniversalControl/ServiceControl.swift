import Darwin
import Foundation
import UniversalControlCore

enum ServiceAction {
    case start
    case stop
    case restart
}

enum LifecycleMutationError: Error, LocalizedError {
    case notLoginUser
    case missing(String)
    case unsafe(String)
    case authorizationDenied
    case foreignJob(String)
    case unknownJob(String)
    case commandFailed(String)
    case startFailed(String)
    case stopFailed(String)
    case notReady(String)
    case listenerOwner(String)
    case listenerExecutable(String)
    case lockFailed

    var errorDescription: String? {
        switch self {
        case .notLoginUser:
            "run this command as the Mac login user without sudo"
        case .missing(let component):
            "the \(component) runtime is missing; run universal-control install"
        case .unsafe(let resource):
            "the \(resource) is unsafe; no changes were made"
        case .authorizationDenied:
            "system authorization was denied; no changes were made"
        case .foreignJob(let component):
            "the \(component) launchd job has a foreign target; no changes were made"
        case .unknownJob(let component):
            "the \(component) launchd job state is unknown; no changes were made"
        case .commandFailed(let command):
            "could not change the \(command) service"
        case .startFailed(let component):
            "the \(component) service did not start correctly"
        case .stopFailed(let component):
            "the \(component) service did not stop correctly"
        case .notReady(let component):
            "the \(component) service did not become ready"
        case .listenerOwner(let component):
            "the \(component) listener has the wrong owner"
        case .listenerExecutable(let component):
            "the \(component) listener has the wrong executable"
        case .lockFailed:
            "could not lock Universal Control changes; no changes were made"
        }
    }
}

final class MutationLock {
    private let descriptor: Int32

    init(url: URL, timeout: TimeInterval? = nil) throws {
        let descriptor = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw LifecycleMutationError.lockFailed }
        guard let metadata = FileMetadata.descriptor(descriptor),
              metadata.isRegular,
              metadata.owner == geteuid(),
              metadata.links == 1
        else {
            close(descriptor)
            throw LifecycleMutationError.lockFailed
        }
        guard fchmod(descriptor, 0o600) == 0 else {
            close(descriptor)
            throw LifecycleMutationError.lockFailed
        }

        if let timeout {
            let deadline = Date().addingTimeInterval(timeout)
            while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
                guard errno == EWOULDBLOCK || errno == EAGAIN, Date() < deadline else {
                    close(descriptor)
                    throw LifecycleMutationError.lockFailed
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        } else if flock(descriptor, LOCK_EX) != 0 {
            close(descriptor)
            throw LifecycleMutationError.lockFailed
        }
        self.descriptor = descriptor
    }

    deinit {
        _ = flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}

private struct ServicePlan {
    let component: ServiceComponent
    let active: Bool
}

struct LifecycleController {
    let inventory: LifecycleInventory

    private let systemOwner: uid_t

    init(inventory: LifecycleInventory, systemOwner: uid_t = 0) {
        self.inventory = inventory
        self.systemOwner = systemOwner
    }

    func validate(_ component: ServiceComponent) throws {
        guard getuid() == inventory.consoleUID, geteuid() != 0 else {
            throw LifecycleMutationError.notLoginUser
        }
        guard FileMetadata.isDirectory(at: inventory.paths.runtimeDirectory) else {
            throw LifecycleMutationError.missing("Universal Control")
        }

        let lock = try MutationLock(url: inventory.mutationLockURL)
        try withExtendedLifetime(lock) {
            try validateLocked(component)
        }
    }

    func validateLocked(_ component: ServiceComponent) throws {
        guard getuid() == inventory.consoleUID, geteuid() != 0 else {
            throw LifecycleMutationError.notLoginUser
        }
        guard FileMetadata.isDirectory(at: inventory.paths.runtimeDirectory) else {
            throw LifecycleMutationError.missing("Universal Control")
        }
        _ = try preflight(component)
    }

    func perform(_ action: ServiceAction, component: ServiceComponent?) throws -> String {
        guard getuid() == inventory.consoleUID, geteuid() != 0 else {
            throw LifecycleMutationError.notLoginUser
        }
        guard FileMetadata.isDirectory(at: inventory.paths.runtimeDirectory) else {
            throw LifecycleMutationError.missing("Universal Control")
        }

        let lock = try MutationLock(url: inventory.mutationLockURL)
        return try withExtendedLifetime(lock) {
            try performLocked(action, component: component)
        }
    }

    func performLocked(_ action: ServiceAction, component: ServiceComponent?) throws -> String {
        let selected = component.map { [$0] } ?? [.handoff, .receiver]
        if selected.contains(.handoff) {
            guard inventory.commands.authorize().succeeded else {
                throw LifecycleMutationError.authorizationDenied
            }
        }
        let plans = try selected.map(preflight)

        switch action {
        case .start:
            return try runStart(plans)
        case .stop:
            return try runStop(plans)
        case .restart:
            return try runRestart(plans)
        }
    }

    private func preflight(_ component: ServiceComponent) throws -> ServicePlan {
        switch component {
        case .handoff:
            return try preflightHandoff()
        case .receiver:
            return try preflightCenter()
        }
    }

    private func validateFile(_ url: URL, owner: uid_t, executable: Bool = false) throws {
        guard PathSafety.hasSafeParentChain(for: url, home: inventory.paths.home, owner: inventory.consoleUID),
              let file = FileMetadata.at(url), file.isSafeManagedFile(owner: owner, executable: executable) else {
            throw LifecycleMutationError.unsafe(url.lastPathComponent)
        }
    }

    private func preflightHandoff() throws -> ServicePlan {
        guard FileMetadata.isRegular(at: inventory.paths.handoffHelper),
              FileMetadata.isExecutable(at: inventory.paths.handoffHelper)
        else {
            throw LifecycleMutationError.missing("handoff")
        }
        guard FileMetadata.isRegular(at: inventory.paths.handoffClient),
              FileMetadata.isExecutable(at: inventory.paths.handoffClient)
        else {
            throw LifecycleMutationError.missing("handoff")
        }
        guard FileMetadata.isRegular(at: inventory.paths.handoffPlist) else {
            throw LifecycleMutationError.missing("handoff")
        }
        try validateFile(inventory.paths.handoffHelper, owner: systemOwner, executable: true)
        try validateFile(inventory.paths.handoffPlist, owner: systemOwner)
        try validateFile(inventory.paths.handoffClient, owner: inventory.consoleUID, executable: true)
        guard LaunchAgentPlist.matchesHandoff(
            inventory.paths.handoffPlist,
            helper: inventory.paths.handoffHelper.path,
            uid: inventory.consoleUID
        ) else {
            throw LifecycleMutationError.unsafe("handoff launch daemon plist")
        }

        let job = rootJob(inventory.handoffJob)
        try validate(job, component: "handoff", executable: inventory.paths.handoffHelper.path,
                     arguments: ["serve", String(inventory.consoleUID)])
        return ServicePlan(component: .handoff, active: true)
    }

    private func preflightCenter() throws -> ServicePlan {
        guard FileMetadata.isDirectory(at: inventory.paths.centerApp),
              FileMetadata.isExecutable(at: inventory.paths.centerBinary) else {
            throw LifecycleMutationError.missing("receiver")
        }
        try validateFile(inventory.paths.centerBinary, owner: inventory.consoleUID, executable: true)
        var peers = [PeerDirection]()
        for direction in PeerDirection.allCases {
            do {
                guard try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID) != nil else {
                    continue
                }
            } catch let error as PeerError {
                throw LifecycleMutationError.unsafe(error.localizedDescription)
            } catch {
                throw LifecycleMutationError.unsafe("\(direction.rawValue) pairing")
            }

            let result = inventory.commands.run(inventory.paths.centerBinary.path, ["validate", direction.rawValue])
            guard result.succeeded else {
                throw LifecycleMutationError.unsafe("\(direction.rawValue) pairing")
            }
            peers.append(direction)
        }

        if FileMetadata.exists(at: inventory.paths.centerPlist) {
            try validateFile(inventory.paths.centerPlist, owner: inventory.consoleUID)
            guard LaunchAgentPlist.matches(
                inventory.paths.centerPlist,
                label: RuntimePaths.receiverLabel,
                arguments: [inventory.paths.centerBinary.path, "listen"]
            ) else {
                throw LifecycleMutationError.unsafe("receiver launch agent plist")
            }
        } else if !peers.isEmpty {
            throw LifecycleMutationError.missing("receiver launch agent plist")
        }

        let job = userJob(inventory.centerJob)
        try validate(job, component: "receiver", executable: inventory.paths.centerBinary.path, arguments: ["listen"])
        return ServicePlan(component: .receiver, active: !peers.isEmpty)
    }

    private func runStart(_ plans: [ServicePlan]) throws -> String {
        var messages = [String]()
        for plan in plans where plan.component == .handoff {
            try start(plan)
            messages.append("Handoff service started.")
        }
        for plan in plans where plan.component == .receiver {
            if plan.active {
                try start(plan)
                messages.append("Receiver service started.")
            } else {
                try stop(plan)
                messages.append("Receiver service inactive: no valid peers are configured.")
            }
        }
        return messages.joined(separator: "\n")
    }

    private func runStop(_ plans: [ServicePlan]) throws -> String {
        var messages = [String]()
        for plan in plans.reversed() {
            if plan.component == .receiver && !plan.active {
                try stop(plan)
                messages.append("Receiver service inactive: no valid peers are configured.")
            } else {
                try stop(plan)
                messages.append("\(plan.component.rawValue.capitalized) service stopped.")
            }
        }
        return messages.joined(separator: "\n")
    }

    private func runRestart(_ plans: [ServicePlan]) throws -> String {
        var messages = [String]()
        for plan in plans.reversed() {
            if plan.component == .receiver && !plan.active {
                try stop(plan)
                messages.append("Receiver service inactive: no valid peers are configured.")
            } else {
                try stop(plan)
            }
        }
        for plan in plans where plan.component == .handoff {
            try start(plan)
            messages.append("Handoff service restarted.")
        }
        for plan in plans where plan.component == .receiver {
            if plan.active {
                try start(plan)
                messages.append("Receiver service restarted.")
            }
        }
        return messages.joined(separator: "\n")
    }

    private func start(_ plan: ServicePlan) throws {
        if case .missing = currentJob(for: plan.component) {
            let result: CommandResult
            if plan.component == .handoff {
                result = inventory.commands.runAsRoot(
                    inventory.commands.launchctl,
                    ["bootstrap", "system", inventory.paths.handoffPlist.path]
                )
            } else {
                result = inventory.commands.run(
                    inventory.commands.launchctl,
                    ["bootstrap", inventory.centerDomain, inventory.paths.centerPlist.path]
                )
            }
            guard result.succeeded else {
                throw LifecycleMutationError.commandFailed(plan.component.rawValue)
            }
        }

        if plan.component == .handoff {
            _ = try waitForLoaded(plan)
            try waitForReady(plan)
        } else if plan.active {
            try waitForListener()
        }
    }

    private func stop(_ plan: ServicePlan) throws {
        let component = plan.component.rawValue
        let state = currentJob(for: plan.component)
        let processID: pid_t?
        switch state {
        case .missing:
            return
        case .unknown:
            throw LifecycleMutationError.unknownJob(component)
        case .loaded(let output):
            guard LaunchdJob(output: output)?.matches(
                executable: executable(for: plan.component),
                arguments: arguments(for: plan.component)
            ) == true else {
                throw LifecycleMutationError.foreignJob(component)
            }
            processID = LaunchdJob(output: output)?.pid
        }
        let result: CommandResult
        if plan.component == .handoff {
            result = inventory.commands.runAsRoot(inventory.commands.launchctl, ["bootout", inventory.handoffJob])
        } else {
            result = inventory.commands.run(inventory.commands.launchctl, ["bootout", inventory.centerJob])
        }
        guard result.succeeded else {
            throw LifecycleMutationError.commandFailed(component)
        }
        try waitForMissing(plan, processID: processID)
    }

    private func waitForLoaded(_ plan: ServicePlan) throws -> String {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            let state = currentJob(for: plan.component)
            if case .loaded(let output) = state {
                guard LaunchdJob(output: output)?.matches(
                    executable: executable(for: plan.component),
                    arguments: arguments(for: plan.component)
                ) == true else {
                    throw LifecycleMutationError.foreignJob(plan.component.rawValue)
                }
                return output
            }
            if case .unknown = state {
                throw LifecycleMutationError.unknownJob(plan.component.rawValue)
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw LifecycleMutationError.startFailed(plan.component.rawValue)
    }

    private func waitForMissing(_ plan: ServicePlan, processID: pid_t?) throws {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            switch currentJob(for: plan.component) {
            case .missing:
                if let processID, inventory.commands.processIsAlive(processID) {
                    Thread.sleep(forTimeInterval: 0.05)
                } else {
                    return
                }
            case .unknown:
                throw LifecycleMutationError.unknownJob(plan.component.rawValue)
            case .loaded:
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        throw LifecycleMutationError.stopFailed(plan.component.rawValue)
    }

    private func waitForReady(_ plan: ServicePlan) throws {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            let state = currentJob(for: plan.component)
            guard case .loaded(let output) = state,
                  LaunchdJob(output: output)?.matches(
                      executable: executable(for: plan.component),
                      arguments: arguments(for: plan.component)
                  ) == true
            else {
                throw LifecycleMutationError.startFailed("handoff")
            }
            if inventory.commands.run(inventory.paths.handoffClient.path, ["ready"]).succeeded { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw LifecycleMutationError.notReady("handoff")
    }

    private func waitForListener() throws {
        switch ReceiverReadiness.wait(inventory: inventory) {
        case .success:
            return
        case .failure(let failure):
            switch failure {
            case .notReady, .inspectionFailed:
                throw LifecycleMutationError.startFailed("receiver")
            case .foreignJob:
                throw LifecycleMutationError.foreignJob("receiver")
            case .unknownJob:
                throw LifecycleMutationError.unknownJob("receiver")
            case .listenerOwner:
                throw LifecycleMutationError.listenerOwner("receiver")
            case .listenerExecutable:
                throw LifecycleMutationError.listenerExecutable("receiver")
            }
        }
    }

    private func currentJob(for component: ServiceComponent) -> JobState {
        component == .receiver ? userJob(inventory.centerJob) : rootJob(inventory.handoffJob)
    }

    private func userJob(_ name: String) -> JobState {
        JobState(inventory.commands.run(inventory.commands.launchctl, ["print", name]), name: name)
    }

    private func rootJob(_ name: String) -> JobState {
        JobState(inventory.commands.runAsRoot(inventory.commands.launchctl, ["print", name]), name: name)
    }

    private func validate(
        _ state: JobState,
        component: String,
        executable: String,
        arguments: [String]
    ) throws {
        switch state {
        case .loaded(let output):
            if LaunchdJob(output: output)?.matches(executable: executable, arguments: arguments) != true {
                throw LifecycleMutationError.foreignJob(component)
            }
        case .missing:
            return
        case .unknown:
            throw LifecycleMutationError.unknownJob(component)
        }
    }

    private func executable(for component: ServiceComponent) -> String {
        component == .receiver ? inventory.paths.centerBinary.path : inventory.paths.handoffHelper.path
    }

    private func arguments(for component: ServiceComponent) -> [String] {
        component == .receiver ? ["listen"] : ["serve", String(inventory.consoleUID)]
    }

}
