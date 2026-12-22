import Foundation
import UniversalControlCore

struct ListenerProcess {
    let pid: pid_t?
    let uid: uid_t?

    init(output: String) {
        var pid: pid_t?
        var uid: uid_t?
        for line in output.split(whereSeparator: \.isNewline) {
            guard let field = line.first else { continue }
            let value = String(line.dropFirst())
            switch field {
            case "p":
                pid = Int32(value).flatMap { $0 > 0 ? $0 : nil }
            case "u":
                uid = uid_t(value)
            default:
                continue
            }
        }
        self.pid = pid
        self.uid = uid
    }
}

enum ReceiverReadinessFailure: Error, Equatable {
    case notReady
    case foreignJob
    case unknownJob
    case listenerOwner
    case listenerExecutable
    case inspectionFailed
}

enum ReceiverReadinessInspection: Equatable {
    case ready
    case waiting
    case failed(ReceiverReadinessFailure)
}

enum ReceiverReadiness {
    static func wait(
        inventory: LifecycleInventory,
        timeout: TimeInterval = 2
    ) -> Result<Void, ReceiverReadinessFailure> {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            switch jobState(inventory: inventory) {
            case .unknown:
                return .failure(.unknownJob)
            case .missing:
                Thread.sleep(forTimeInterval: 0.05)
            case .loaded(let output):
                switch inspect(jobOutput: output, inventory: inventory) {
                case .ready:
                    return .success(())
                case .waiting:
                    Thread.sleep(forTimeInterval: 0.05)
                case .failed(let failure):
                    return .failure(failure)
                }
            }
        }
        return .failure(.notReady)
    }

    static func inspect(
        jobOutput: String,
        inventory: LifecycleInventory
    ) -> ReceiverReadinessInspection {
        guard let job = LaunchdJob(output: jobOutput),
              job.matches(executable: inventory.paths.centerBinary.path, arguments: ["listen"])
        else {
            return .failed(.foreignJob)
        }
        guard let pid = job.pid else { return .waiting }
        return inspectListener(pid: pid, inventory: inventory)
    }

    static func inspectListener(
        pid: pid_t,
        inventory: LifecycleInventory
    ) -> ReceiverReadinessInspection {
        inspectPort(inventory: inventory, expectedPID: pid)
    }

    static func inspectPort(inventory: LifecycleInventory, expectedPID: pid_t? = nil) -> ReceiverReadinessInspection {
        let filter = expectedPID.map { ["-a", "-p", String($0)] } ?? []
        let result = inventory.commands.run(
            inventory.commands.lsof,
            ["-nP"] + filter + ["-iTCP:49372", "-sTCP:LISTEN", "-F", "pu"]
        )
        if result.status == 1 { return .waiting }
        guard result.status == 0 else { return .failed(.inspectionFailed) }

        let process = ListenerProcess(output: result.output)
        guard let pid = process.pid, expectedPID == nil || pid == expectedPID,
              inventory.commands.executablePath(pid) == inventory.paths.centerBinary.path else {
            return .failed(.listenerExecutable)
        }
        guard process.uid == inventory.consoleUID else {
            return .failed(.listenerOwner)
        }
        return .ready
    }

    private static func jobState(inventory: LifecycleInventory) -> JobState {
        let result = inventory.commands.run(
            inventory.commands.launchctl,
            ["print", inventory.centerJob]
        )
        return JobState(result, name: inventory.centerJob)
    }
}
