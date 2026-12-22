import ArgumentParser
import Foundation
import UniversalControlCore

struct UniversalControlFailure: Error, LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

enum Direction: String, CaseIterable, ExpressibleByArgument {
    case west
    case east
}

enum PeerSelection: String, CaseIterable, ExpressibleByArgument {
    case west
    case east
    case all
}

enum ServiceComponent: String, CaseIterable, ExpressibleByArgument {
    case handoff
    case receiver
}

struct UniversalControlCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "universal-control",
        abstract: "Control Universal Control helpers and navigation.",
        subcommands: [
            Help.self,
            Install.self,
            Status.self,
            Start.self,
            Stop.self,
            Restart.self,
            Keygen.self,
            Pair.self,
            Peers.self,
            Swap.self,
            Ping.self,
            Logs.self,
            Move.self,
            Center.self,
            Doctor.self,
            Unpair.self,
            Uninstall.self,
        ]
    )

    static func commandType(named name: String) -> ParsableCommand.Type? {
        configuration.subcommands.first { $0.configuration.commandName == name }
    }
}

struct Help: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "help",
        abstract: "Show help for a command."
    )

    @Argument(help: "The command to explain.")
    var command: String?

    mutating func run() throws {
        guard let command else {
            print(UniversalControlCommand.helpMessage())
            return
        }
        guard let type = UniversalControlCommand.commandType(named: command) else {
            throw ExitCode.validationFailure
        }
        print(UniversalControlCommand.helpMessage(for: type))
    }
}

struct Install: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Install or repair the local helpers."
    )

    mutating func run() throws {
        do {
            let fallback = URL(fileURLWithPath: CommandLine.arguments.first ?? "universal-control")
            let inventory = try LifecycleInventory()
            print(try InstallController(
                inventory: inventory,
                release: ReleaseArtifacts(executableURL: ReleaseArtifacts.currentExecutableURL(fallback: fallback))
            ).perform())
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Status: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status",
        abstract: "Inspect local installation and service state."
    )

    mutating func run() throws {
        var inspector = try LifecycleInspector(inventory: LifecycleInventory())
        print(inspector.inspect(localOnly: true))
        for line in inspector.statusLines() { print(line) }
        if !inspector.findings.isEmpty {
            for finding in inspector.findings { FileHandle.standardError.write(Data("FAIL: \(finding)\n".utf8)) }
            throw ExitCode.failure
        }
    }
}

struct Start: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "start",
        abstract: "Start one or both installed helpers."
    )

    @Argument(help: "The helper to start.")
    var component: ServiceComponent?

    mutating func run() throws {
        do {
            print(try LifecycleController(inventory: LifecycleInventory()).perform(.start, component: component))
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Stop: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "stop",
        abstract: "Stop one or both installed helpers."
    )

    @Argument(help: "The helper to stop.")
    var component: ServiceComponent?

    mutating func run() throws {
        do {
            print(try LifecycleController(inventory: LifecycleInventory()).perform(.stop, component: component))
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Restart: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "restart",
        abstract: "Restart one or both installed helpers."
    )

    @Argument(help: "The helper to restart.")
    var component: ServiceComponent?

    mutating func run() throws {
        do {
            print(try LifecycleController(inventory: LifecycleInventory()).perform(.restart, component: component))
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Keygen: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "keygen",
        abstract: "Create a private pairing key file."
    )

    @Argument(help: "A new private key file path.")
    var file: String

    mutating func run() throws {
        do {
            print(try PairingController.generateKey(at: URL(fileURLWithPath: file)))
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Pair: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pair",
        abstract: "Configure one local peer edge.",
        discussion: "Configure west on one Mac and east on the other with the same key. "
            + "Use --key-file for a private key file or enter the key when prompted. "
            + "After local success, configure the reciprocal edge on the peer Mac."
    )

    @Argument(help: "The local edge.")
    var direction: Direction

    @Argument(help: "The peer host.")
    var host: String

    @Option(name: .customLong("key-file"), help: "Read the key from a private file.")
    var keyFile: String?

    mutating func run() throws {
        guard Peer.isValidHost(host) else { throw ExitCode.validationFailure }
        do {
            guard let peerDirection = PeerDirection(rawValue: direction.rawValue) else {
                throw UniversalControlFailure("the peer direction is invalid")
            }
            let inventory = try LifecycleInventory()
            print(try PairingController(inventory: inventory).pair(
                direction: peerDirection,
                host: host,
                keyFile: keyFile.map { URL(fileURLWithPath: $0) }
            ))
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Peers: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "peers",
        abstract: "List configured peer directions."
    )

    mutating func run() throws {
        let inspector = try LifecycleInspector(inventory: LifecycleInventory())
        let report = inspector.peerReport()
        for line in report.lines { print(line) }
        if report.failed { throw ExitCode.failure }
    }
}

struct Swap: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swap",
        abstract: "Exchange the local west and east peers."
    )

    mutating func run() throws {
        do {
            print(try SwapController(inventory: LifecycleInventory()).perform())
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Ping: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ping",
        abstract: "Check authenticated peer replies."
    )

    @Argument(help: "Check west, east or all configured peers.")
    var target: PeerSelection

    mutating func run() throws {
        let report = PingController(paths: RuntimePaths()).run(target)
        if report.checked == 0 && report.failures.isEmpty {
            throw UniversalControlFailure("no peers configured")
        }
        for direction in report.reachable {
            print("\(direction.rawValue): reachable")
        }
        for failure in report.failures {
            FileHandle.standardError.write(
                Data("universal-control: \(failure.direction.rawValue) peer check failed: \(failure.message)\n".utf8)
            )
        }
        if !report.succeeded { throw ExitCode.failure }
    }
}

struct PingReport {
    var checked = 0
    var reachable = [PeerDirection]()
    var failures = [(direction: PeerDirection, message: String)]()

    var succeeded: Bool {
        checked > 0 && failures.isEmpty
    }
}

struct PingController {
    typealias Request = (_ action: CenterAction, _ peer: Peer, _ deadline: Date) throws -> Void

    let paths: RuntimePaths
    private let request: Request

    init(paths: RuntimePaths, request: Request? = nil) {
        self.paths = paths
        self.request = request ?? { action, peer, deadline in
            try CenterLauncher(paths: paths).request(action, peer: peer, deadline: deadline)
        }
    }

    func run(_ target: PeerSelection) -> PingReport {
        let directions: [PeerDirection] = switch target {
        case .west: [.west]
        case .east: [.east]
        case .all: PeerDirection.allCases
        }
        var report = PingReport()
        for direction in directions {
            do {
                guard let peer = try Peer.load(direction: direction, from: paths) else {
                    if target == .all { continue }
                    throw UniversalControlFailure("\(direction.rawValue) has no configured peer")
                }
                report.checked += 1
                try request(.ping, peer, Date().addingTimeInterval(5))
                report.reachable.append(direction)
            } catch {
                report.failures.append((direction, error.localizedDescription))
            }
        }
        return report
    }
}

struct Logs: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "logs",
        abstract: "Show local Universal Control service events."
    )

    @Flag(name: .long, help: "Continue following new events.")
    var follow = false

    mutating func run() throws {
        do {
            let controller = LogController(commands: SystemCommands())
            if follow {
                try controller.follow()
            } else {
                FileHandle.standardOutput.write(Data(try controller.show().utf8))
            }
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Move: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "move",
        abstract: "Move the pointer across a local or paired edge."
    )

    @Argument(help: "The movement direction.")
    var direction: Direction

    mutating func run() throws {
        do {
            guard let peerDirection = PeerDirection(rawValue: direction.rawValue) else {
                throw UniversalControlFailure("the movement direction is invalid")
            }
            let output = try MoveController(inventory: LifecycleInventory()).perform(direction: peerDirection)
            if !output.isEmpty { FileHandle.standardOutput.write(Data(output.utf8)) }
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Center: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "center",
        abstract: "Center and focus the current local display."
    )

    mutating func run() throws {
        try run(arrival: { try Arrival().arrive() })
    }

    mutating func run(arrival: () throws -> Void) throws {
        do {
            try arrival()
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "doctor",
        abstract: "Diagnose installed helpers and peer access."
    )

    mutating func run() throws {
        var inspector = try LifecycleInspector(inventory: LifecycleInventory())
        print(inspector.inspect(localOnly: false))
        for line in inspector.doctorLines() { print(line) }
        for finding in inspector.findings { FileHandle.standardError.write(Data("FAIL: \(finding)\n".utf8)) }
        if !inspector.findings.isEmpty { throw ExitCode.failure }
    }
}

struct Unpair: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "unpair",
        abstract: "Remove one or all local peer mappings."
    )

    @Argument(help: "The peer direction to remove.")
    var target: PeerSelection

    mutating func run() throws {
        do {
            print(try CleanupController(inventory: LifecycleInventory()).unpair(target))
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}

struct Uninstall: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uninstall",
        abstract: "Remove managed helpers and pairings."
    )

    mutating func run() throws {
        do {
            print(try CleanupController(inventory: LifecycleInventory()).uninstall())
        } catch {
            throw UniversalControlFailure(error.localizedDescription)
        }
    }
}
