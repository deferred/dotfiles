import Foundation
import Synchronization

struct MonitorProfile: Codable, Equatable {
    let target: Identity
    let here, away: UInt16

    static func load(_ store: Store) throws -> Self? {
        do {
            guard let profile: Self = try store.load("profile.json"),
                  profile.target.valid, profile.here != profile.away else { return nil }
            return profile
        } catch is DecodingError {
            return nil
        }
    }
}

extension Discovery {
    func input(_ target: Identity) throws -> UInt16 {
        guard unique(target, in: try list(all: true)) else { throw Failure("Cannot identify monitor") }
        let text = try run("m1ddc", ["--read-wait", "100", "display", "serial=\(target.serial)", "get", "input"])
        guard text.allSatisfy(\.isNumber), let value = UInt16(text) else { throw Failure("Invalid input reading") }
        return value
    }
}

final class Events: Sendable {
    struct State: Sendable {
        var stopped = false
        var sleeping = false
        var generation = 0
    }
    private let state = Mutex(State())
    var snapshot: State { state.withLock { $0 } }
    func change(sleeping: Bool? = nil, stop: Bool = false) {
        state.withLock {
            if let sleeping { $0.sleeping = sleeping }
            if stop { $0.stopped = true }
            $0.generation += 1
        }
    }

    func signals() -> [DispatchSourceSignal] {
        [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { self.change(stop: true) }
            source.resume()
            return source
        }
    }
}

package struct Setup {
    var control = DisplayControl()
    var events = Events()
    var prompt: (String) throws -> String = { message in
        print(message)
        guard let line = readLine() else { throw Failure("Setup cancelled") }
        return line
    }
    var now: () -> ContinuousClock.Instant = { .now }
    var wait: () -> Void = { Thread.sleep(forTimeInterval: 1) }
    var report: (String) -> Void = { print($0) }

    package static func start() throws {
        var setup = Setup()
        let lock = try WriterLock(setup.control.store)
        defer { withExtendedLifetime(lock) {} }
        guard try !WriterLock.busy(setup.control.store, name: "restore.lock") else { throw Failure("Restore in progress") }
        let events = setup.events
        let signals = events.signals()
        defer { signals.forEach { $0.cancel() } }
        setup.prompt = { message in
            print(message)
            var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            while !events.snapshot.stopped {
                if try WriterLock.busy(Store(), name: "restore.lock") { break }
                let ready = poll(&input, 1, 200)
                if ready == 0 { continue }
                if ready > 0, let answer = readLine() { return answer }
                break
            }
            throw Failure("Setup cancelled")
        }
        try setup.run()
    }

    func pair(_ target: Identity, _ message: String) throws -> UInt16 {
        guard try prompt(message + " Press Return to confirm.").isEmpty else { throw Failure("Setup cancelled") }
        let first = try control.discovery.input(target)
        wait()
        guard try control.discovery.input(target) == first else { throw Failure("Unstable input") }
        return first
    }

    func run() throws {
        guard try control.store.recovery() == nil else { throw Failure("Run baton restore first") }
        let choices = try control.discovery.candidates(report: report)
        guard let first = choices.first else { throw Failure("No external monitor with a unique serial and desktop") }
        var target = first.target
        if choices.count > 1 {
            for (index, item) in choices.enumerated() { report("\(index + 1): \(item.name) (\(item.target.serial))") }
            guard let number = try Int(prompt("Choose a monitor number:")), (1...choices.count).contains(number) else {
                throw Failure("Invalid selection")
            }
            target = choices[number - 1].target
        }
        let here = try pair(target, "Select this Mac on the monitor.")
        let away = try pair(target, "Select the other input.")
        guard here != away else { throw Failure("Both inputs gave the same reading") }
        guard try prompt("Temporarily disable this desktop? Type yes to continue.") == "yes" else {
            throw Failure("Setup cancelled")
        }
        do {
            try control.disable(target) { !events.snapshot.stopped }
            print("Select this Mac again within 60 seconds.")
            let deadline = now() + .seconds(60)
            var matches = 0
            while matches < 2 {
                if try WriterLock.busy(control.store, name: "restore.lock") { throw Failure("Restore requested") }
                guard !events.snapshot.stopped, now() < deadline else { throw Failure("Return test cancelled or expired") }
                guard try control.offline(target) else { throw Failure("Desktop no longer disabled") }
                matches = try control.discovery.input(target) == here ? matches + 1 : 0
                if matches < 2 { wait() }
            }
            guard now() <= deadline, try control.offline(target) else { throw Failure("Return test failed") }
        } catch {
            try control.restore()
            throw error
        }
        try control.restore()
        guard !events.snapshot.stopped else { throw Failure("Setup cancelled") }
        try control.store.save(MonitorProfile(target: target, here: here, away: away), "profile.json")
    }
}
