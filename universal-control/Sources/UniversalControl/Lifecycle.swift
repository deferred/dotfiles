import Darwin
import Foundation
import UniversalControlCore

struct LifecycleInventory {
    let paths: RuntimePaths
    let commands: SystemCommands
    let consoleUID: uid_t
    let centerDomain: String
    let centerJob: String
    let handoffJob = "system/\(RuntimePaths.handoffLabel)"

    var mutationLockURL: URL {
        paths.home.appendingPathComponent(".universal-control.lifecycle.lock")
    }

    init(paths: RuntimePaths = RuntimePaths(), commands: SystemCommands = SystemCommands()) throws {
        self.paths = paths
        self.commands = commands
        guard let uid = commands.consoleUID() else { throw LifecycleError.consoleUserUnavailable }
        consoleUID = uid
        centerDomain = "gui/\(uid)"
        centerJob = "gui/\(uid)/\(RuntimePaths.receiverLabel)"
    }
}

enum LifecycleError: Error, LocalizedError {
    case consoleUserUnavailable
    case inspectionFailed(String)

    var errorDescription: String? {
        switch self {
        case .consoleUserUnavailable: "could not identify the Mac login user"
        case .inspectionFailed(let message): message
        }
    }
}

enum JobState {
    case loaded(String)
    case missing
    case unknown

    init(_ result: CommandResult, name: String) {
        let label = name.split(separator: "/").last.map(String.init) ?? name
        if result.succeeded {
            self = .loaded(result.output)
        } else if result.error.contains("Could not find service \"\(label)\" in domain") {
            self = .missing
        } else {
            self = .unknown
        }
    }
}

struct LifecycleInspector {
    let inventory: LifecycleInventory
    private let networkCheck: (Peer) throws -> Void

    private(set) var configuredPeers: [PeerDirection] = []
    private(set) var validPeers: [PeerDirection] = []
    private(set) var authenticatedPeers: [PeerDirection] = []
    private(set) var peerHealth: [String: String] = [:]
    private(set) var findings: [String] = []
    private(set) var handoffServiceState = "missing"
    private(set) var handoffReady = false
    private(set) var centerServiceState = "missing"
    private(set) var listenerState = "absent"
    private(set) var pointerState = "unknown"
    private(set) var installed = false

    private var diagnoseServices = false

    init(inventory: LifecycleInventory, networkCheck: ((Peer) throws -> Void)? = nil) {
        self.inventory = inventory
        self.networkCheck = networkCheck ?? { peer in
            try CenterLauncher(paths: inventory.paths).request(
                .ping,
                peer: peer,
                deadline: Date().addingTimeInterval(5)
            )
        }
    }

    mutating func inspect(localOnly: Bool) -> String {
        configuredPeers = []
        validPeers = []
        authenticatedPeers = []
        peerHealth = [:]
        findings = []
        handoffReady = false
        diagnoseServices = !localOnly

        let centerJob = job(inventory.centerJob)
        let handoffJob = job(inventory.handoffJob)
        installed = hasInstalledResource() || isLoaded(centerJob) || isLoaded(handoffJob)

        inspectPeer(.west)
        inspectPeer(.east)
        inspectHandoff(handoffJob)
        inspectCenter(centerJob)
        inspectListener(centerJob)

        if !localOnly {
            inspectNetwork()
        }

        if !installed && findings.isEmpty {
            return "Universal Control helpers are not installed."
        }
        if installed && validPeers.isEmpty && findings.isEmpty {
            return "Universal Control helpers are installed but unpaired."
        }
        if !validPeers.isEmpty {
            return "Universal Control helpers are paired for: \(validPeers.map(\.rawValue).joined(separator: " "))."
        }
        return "Universal Control helpers are installed."
    }

    func statusLines() -> [String] {
        let peers = configuredPeers.isEmpty
            ? "none"
            : configuredPeers.map(\.rawValue).joined(separator: " ")
        return [
            "Installation: \(installed ? "installed" : "absent")",
            "Handoff service: \(handoffServiceState)",
            "Receiver service: \(centerServiceState)",
            "Receiver listener: \(listenerState)",
            "Pointer: \(pointerState)",
            "Peers: \(peers)",
        ]
    }

    func doctorLines() -> [String] {
        let handoff = handoffReady ? "ready" : handoffServiceState
        let receiver = "\(centerServiceState), listener \(listenerState)"
        let peers = PeerDirection.allCases.map { direction in
            "Peer \(direction.rawValue): \(peerHealth[direction.rawValue] ?? "not checked")"
        }
        return ["Handoff: \(handoff)", "Receiver: \(receiver)"] + peers
    }

    func peerReport() -> (lines: [String], failed: Bool) {
        var lines = [String]()
        var failed = false
        for direction in PeerDirection.allCases {
            do {
                if let peer = try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID) {
                    lines.append("\(direction.rawValue): \(peer.host)")
                } else {
                    lines.append("\(direction.rawValue): none")
                }
            } catch {
                lines.append("\(direction.rawValue): unsafe")
                failed = true
            }
        }
        return (lines, failed)
    }

    private mutating func inspectPeer(_ direction: PeerDirection) {
        do {
            guard try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID) != nil else {
                peerHealth[direction.rawValue] = "not configured"
                return
            }
            configuredPeers.append(direction)
            peerHealth[direction.rawValue] = "credentials valid"

            guard FileMetadata.isRegular(at: inventory.paths.centerBinary),
                  FileMetadata.isExecutable(at: inventory.paths.centerBinary)
            else {
                peerHealth[direction.rawValue] = "credentials valid, receiver validation unavailable"
                return
            }
            let result = inventory.commands.run(inventory.paths.centerBinary.path, ["validate", direction.rawValue])
            guard result.succeeded else {
                if result.status == 1 {
                    peerHealth[direction.rawValue] = "credentials valid, pairing invalid"
                    findings.append("\(direction.rawValue) pairing is invalid")
                } else {
                    peerHealth[direction.rawValue] = "credentials valid, pairing could not be validated"
                    findings.append("\(direction.rawValue) pairing could not be validated")
                }
                return
            }
            validPeers.append(direction)
        } catch let error as PeerError {
            peerHealth[direction.rawValue] = "unsafe credentials"
            findings.append(error.localizedDescription)
        } catch {
            peerHealth[direction.rawValue] = "credentials could not be inspected"
            findings.append("\(direction.rawValue) pairing could not be inspected")
        }
    }

    private mutating func inspectHandoff(_ state: JobState) {
        let resources = [
            inventory.paths.handoffHelper,
            inventory.paths.handoffPlist,
            inventory.paths.handoffClient,
            inventory.paths.handoffSocket,
        ]
        let present = resources.contains { FileMetadata.exists(at: $0) }
        let loaded = isLoaded(state)
        handoffServiceState = serviceState(state, resourcesPresent: present, center: false)

        if !present && !loaded {
            pointerState = "unknown"
            if case .unknown = state {
                findings.append("the handoff launch daemon state could not be inspected")
            } else if installed {
                findings.append("Missing handoff; run universal-control install.")
            }
            return
        }

        if !FileMetadata.isRegular(at: inventory.paths.handoffHelper)
            || !FileMetadata.isExecutable(at: inventory.paths.handoffHelper) {
            findings.append("the handoff helper is missing or unsafe")
        }
        if !FileMetadata.isRegular(at: inventory.paths.handoffClient)
            || !FileMetadata.isExecutable(at: inventory.paths.handoffClient) {
            findings.append("the handoff client is missing or unsafe")
        } else {
            let ready = inventory.commands.run(inventory.paths.handoffClient.path, ["ready"])
            if ready.succeeded {
                handoffReady = true
            } else if diagnoseServices || loaded {
                findings.append("the handoff client is not ready")
            }

            let status = inventory.commands.run(inventory.paths.handoffClient.path, ["status"])
            let value = status.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if status.succeeded && (value == "local" || value == "remote") {
                pointerState = value
            } else if diagnoseServices || loaded {
                findings.append("the pointer state could not be inspected")
            }
        }
        if !FileMetadata.isRegular(at: inventory.paths.handoffPlist) {
            findings.append("the handoff launch daemon plist is missing or unsafe")
        } else if !LaunchAgentPlist.matchesHandoff(
            inventory.paths.handoffPlist,
            helper: inventory.paths.handoffHelper.path,
            uid: inventory.consoleUID
        ) {
            findings.append("the handoff launch daemon plist has an unexpected target")
        }
        if loaded && !socket(inventory.paths.handoffSocket) {
            findings.append("the handoff socket is missing or unsafe")
        }

        switch state {
        case .loaded(let output):
            if LaunchdJob(output: output)?.matches(
                executable: inventory.paths.handoffHelper.path,
                arguments: ["serve", String(inventory.consoleUID)]
            ) != true {
                findings.append("the handoff launch daemon has an unexpected target")
            }
        case .missing:
            if diagnoseServices { findings.append("the handoff launch daemon is not loaded") }
        case .unknown:
            findings.append("the handoff launch daemon state could not be inspected")
        }

        if !present && loaded {
            findings.append("the handoff launch daemon is loaded without its installed files")
        }
    }

    private mutating func inspectCenter(_ state: JobState) {
        let resources = [
            inventory.paths.centerApp,
            inventory.paths.centerPlist,
            inventory.paths.peerURL(for: .west),
            inventory.paths.peerURL(for: .east),
        ]
        let present = resources.contains { FileMetadata.exists(at: $0) }
        let loaded = isLoaded(state)
        centerServiceState = serviceState(state, resourcesPresent: present, center: true)

        if !present && !loaded {
            if case .unknown = state {
                findings.append("the receiver launch agent state could not be inspected")
            } else if installed {
                findings.append("Missing receiver; run universal-control install.")
            }
            return
        }

        if !FileMetadata.isDirectory(at: inventory.paths.centerApp)
            || !FileMetadata.isRegular(at: inventory.paths.centerBinary)
            || !FileMetadata.isExecutable(at: inventory.paths.centerBinary) {
            findings.append("the receiver app is missing or unsafe")
        }
        if !configuredPeers.isEmpty {
            if !FileMetadata.isRegular(at: inventory.paths.centerPlist) {
                findings.append("the receiver launch agent plist is missing or unsafe")
            } else if !LaunchAgentPlist.matches(
                inventory.paths.centerPlist,
                label: RuntimePaths.receiverLabel,
                arguments: [inventory.paths.centerBinary.path, "listen"]
            ) {
                findings.append("the receiver launch agent plist has an unexpected target")
            }
        } else if FileMetadata.exists(at: inventory.paths.centerPlist) {
            findings.append("the receiver launch agent plist is stale without a valid peer")
        }

        switch state {
        case .loaded(let output):
            if LaunchdJob(output: output)?.matches(
                executable: inventory.paths.centerBinary.path,
                arguments: ["listen"]
            ) != true {
                findings.append("the receiver launch agent has an unexpected target")
            }
            if validPeers.isEmpty {
                findings.append("the receiver launch agent is stale without a valid peer")
            }
        case .missing:
            if !validPeers.isEmpty && diagnoseServices {
                findings.append("the receiver launch agent is not loaded")
            }
        case .unknown:
            findings.append("the receiver launch agent state could not be inspected")
        }

        if !present && loaded {
            findings.append("the receiver launch agent is loaded without its installed files")
        }
    }

    private mutating func inspectListener(_ state: JobState) {
        if case .loaded(let output) = state {
            guard let pid = LaunchdJob(output: output)?.pid else {
                listenerState = "unknown"
                findings.append("the receiver listener PID could not be inspected")
                return
            }
            switch ReceiverReadiness.inspectListener(pid: pid, inventory: inventory) {
            case .ready:
                listenerState = "listening"
                if validPeers.isEmpty { findings.append("TCP port 49372 has a stale receiver listener") }
            case .waiting:
                listenerState = centerResourcesPresent() || isLoaded(state) ? "stopped" : "absent"
                if !validPeers.isEmpty && diagnoseServices {
                    findings.append("the receiver is not listening on TCP port 49372")
                }
            case .failed(.listenerOwner):
                listenerState = "unknown"
                findings.append("the receiver listener has the wrong owner")
            case .failed(.listenerExecutable):
                listenerState = "unknown"
                findings.append("the receiver listener has the wrong executable")
            case .failed:
                listenerState = "unknown"
                findings.append("TCP listener state could not be inspected")
            }
            return
        }

        switch ReceiverReadiness.inspectPort(inventory: inventory) {
        case .ready:
            listenerState = "listening"
            if validPeers.isEmpty { findings.append("TCP port 49372 has a stale receiver listener") }
        case .waiting:
            listenerState = centerResourcesPresent() || isLoaded(state) ? "stopped" : "absent"
            if !validPeers.isEmpty && diagnoseServices {
                findings.append("the receiver is not listening on TCP port 49372")
            }
        case .failed(.listenerOwner):
            listenerState = "occupied"
            findings.append("TCP port 49372 is occupied by another user")
        case .failed(.listenerExecutable):
            listenerState = "occupied"
            findings.append("TCP port 49372 is occupied by another process")
        case .failed:
            listenerState = "unknown"
            findings.append("TCP listener state could not be inspected")
        }
    }

    private mutating func inspectNetwork() {
        for direction in validPeers {
            do {
                guard let peer = try Peer.load(direction: direction, from: inventory.paths, owner: inventory.consoleUID) else {
                    continue
                }
                try networkCheck(peer)
                authenticatedPeers.append(direction)
                peerHealth[direction.rawValue] = "credentials valid, authenticated reply received"
            } catch {
                peerHealth[direction.rawValue] = "credentials valid, no authenticated reply"
                findings.append(
                    "\(direction.rawValue) peer did not reply. A timeout can mean the peer is offline or Local Network "
                        + "access is denied. Check the peer and Local Network access on both Macs, then retry "
                        + "universal-control ping \(direction.rawValue)"
                )
            }
        }
    }

    private func job(_ name: String) -> JobState {
        let result = inventory.commands.run(inventory.commands.launchctl, ["print", name])
        return JobState(result, name: name)
    }

    private func hasInstalledResource() -> Bool {
        [
            inventory.paths.centerApp,
            inventory.paths.centerPlist,
            inventory.paths.handoffHelper,
            inventory.paths.handoffPlist,
            inventory.paths.handoffClient,
            inventory.paths.handoffSocket,
            inventory.paths.peerURL(for: .west),
            inventory.paths.peerURL(for: .east),
        ].contains { FileMetadata.exists(at: $0) }
    }

    private func centerResourcesPresent() -> Bool {
        [
            inventory.paths.centerApp,
            inventory.paths.centerPlist,
            inventory.paths.peerURL(for: .west),
            inventory.paths.peerURL(for: .east),
        ].contains { FileMetadata.exists(at: $0) }
    }

    private func serviceState(_ state: JobState, resourcesPresent: Bool, center: Bool) -> String {
        switch state {
        case .loaded(let output): return LaunchdJob(output: output)?.pid == nil ? "loaded" : "running"
        case .missing:
            if !resourcesPresent { return "missing" }
            if center && configuredPeers.isEmpty { return "inactive" }
            return "stopped"
        case .unknown: return "unknown"
        }
    }

    private func isLoaded(_ state: JobState) -> Bool {
        if case .loaded = state { return true }
        return false
    }

    private func socket(_ url: URL) -> Bool {
        guard let metadata = FileMetadata.at(url), metadata.isSocket else { return false }
        return metadata.owner == inventory.consoleUID && metadata.mode == 0o600
    }
}
