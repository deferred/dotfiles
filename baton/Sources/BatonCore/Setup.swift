import Foundation

package struct Setup {
    var control = DisplayControl()
    var events = Events()
    var terminal = SetupTerminal()
    var now: () -> ContinuousClock.Instant = { .now }
    var wait: () -> Void = { Thread.sleep(forTimeInterval: 1) }

    package static func start() throws {
        guard isatty(STDIN_FILENO) == 1 else { throw Failure("Run baton setup in an interactive terminal.") }
        var setup = Setup()
        let signals = setup.events.signals()
        defer { signals.forEach { $0.cancel() } }
        setup.terminal.running = { [setup] in setup.running }
        try setup.run()
    }

    private var running: Bool {
        !events.snapshot.stopped && (try? WriterLock.busy(control.store, name: "restore.lock")) == false
    }

    private func pair(_ target: Identity) throws -> UInt16? {
        terminal.progress("Reading input…")
        defer { terminal.clearProgress() }
        guard try control.online(target) else { throw Failure("Connection changed. Run baton setup again.") }
        let first = try control.discovery.input(target)
        wait()
        let second = try control.discovery.input(target)
        guard try control.online(target) else { throw Failure("Connection changed. Run baton setup again.") }
        return first == second ? first : nil
    }

    private func learn(_ target: Identity, excluding inputs: [UInt16]) throws -> UInt16 {
        let prompt = inputs.isEmpty
            ? "Press Return when the monitor shows this Mac."
            : "Switch the monitor to another computer, then press Return on this Mac."
        while running {
            guard try terminal.ask(prompt).isEmpty else {
                terminal.warning("Press Return without typing, or Ctrl+C to cancel.")
                continue
            }
            do {
                guard let input = try pair(target) else {
                    terminal.warning("The input changed. Wait for the picture to settle, then try again.")
                    continue
                }
                guard !inputs.contains(input) else {
                    terminal.warning("You already added this input. Switch to a different one.")
                    continue
                }
                terminal.success(inputs.isEmpty ? "This Mac detected" : "Other input detected")
                return input
            } catch is Discovery.InputUnavailable {
                terminal.warning("Couldn't read the input. Check the monitor's input menu and try again.")
            }
        }
        throw Failure("Setup cancelled.")
    }

    private struct Monitor {
        enum State: String {
            case new = "Not configured"
            case saved = "Configured"
            case incomplete = "Needs setup"
            case unavailable = "Unavailable"
            case recovery = "Recovery pending"
        }

        let target: Identity
        let name: String
        let state: State
        var title: String { target.title(name) }
    }

    private func choose(profiles: [UUID: MonitorProfile], recovery: [UUID: Recovery]) throws -> Monitor {
        var monitors: [Monitor] = []
        func pending(_ target: Identity) -> Bool {
            recovery.values.contains { $0.target.conflicts(with: target) }
        }
        do {
            for (target, name) in try control.discovery.candidates(report: terminal.warning) where !pending(target) {
                if let profile = profiles[target.uuid], profile.target == target {
                    monitors.append(Monitor(target: target, name: name, state: profile.needsSetup ? .incomplete : .saved))
                } else if profiles.values.contains(where: { $0.target.conflicts(with: target) }) {
                    terminal.warning("\(name) uses a different connection. Reconnect the original port or remove the old setup first.")
                } else {
                    monitors.append(Monitor(target: target, name: name, state: .new))
                }
            }
        } catch {
            guard !profiles.isEmpty || !recovery.isEmpty else { throw error }
            terminal.warning("Couldn't check connected monitors: \(error). Showing saved connections only.")
        }
        for profile in profiles.values.sorted(by: { $0.target.serial < $1.target.serial }) {
            if !pending(profile.target), !monitors.contains(where: { $0.target == profile.target }) {
                monitors.append(Monitor(target: profile.target, name: "Saved monitor", state: .unavailable))
            }
        }
        for record in recovery.values.sorted(by: { $0.target.serial < $1.target.serial }) {
            monitors.append(Monitor(target: record.target, name: "Saved connection", state: .recovery))
        }
        guard let first = monitors.first else { throw Failure("Connect a shared monitor and run baton setup again.") }
        if monitors.count == 1 { return first }
        terminal.heading("Which monitor do you want to configure?")
        let index = try terminal.menu(monitors.map { "\($0.title)  (\($0.state.rawValue))" })
        return monitors[index]
    }

    func run() throws {
        let lock = try WriterLock(control.store)
        defer { withExtendedLifetime(lock) {} }
        guard running else { throw Failure("Restore in progress") }
        var profiles = try MonitorProfile.load(control.store)
        let recovery = try control.store.recovery()
        let monitor = try choose(profiles: profiles, recovery: recovery)
        let target = monitor.target
        terminal.heading(monitor.title)
        terminal.line("")
        switch monitor.state {
        case .recovery:
            terminal.warning("Recovery pending. Reconnect the original port and run baton stop.")
            guard try terminal.menu(["Cancel setup", "Retire old connection"]) == 1 else {
                throw Failure("Setup cancelled. Run baton stop to restore the monitor.")
            }
            try retire(target, profiles: profiles, recovery: recovery)
            return
        case .unavailable:
            terminal.line("This saved monitor is unavailable. Reconnect it to update its inputs.")
        case .saved, .incomplete:
            if monitor.state == .incomplete { terminal.warning("Finish setup to enable switching on this monitor.") }
            if try terminal.menu(["Update inputs", "Remove configuration"]) == 0 {
                try configure(monitor, profiles: profiles)
                return
            }
        case .new:
            try configure(monitor, profiles: profiles)
            return
        }
        guard try terminal.confirm("Remove the saved inputs for \(monitor.title)?"), running else {
            throw Failure("Removal cancelled.")
        }
        profiles[target.uuid] = nil
        try control.store.save(profiles)
        terminal.success("Removed the configuration for \(monitor.title).")
    }

    private func configure(_ monitor: Monitor, profiles: [UUID: MonitorProfile]) throws {
        var profiles = profiles
        let target = monitor.target
        terminal.line("Keep this terminal visible on another screen. Press Ctrl+C to cancel.")

        terminal.line("")
        let here = try learn(target, excluding: [])
        var away: [UInt16] = []
        repeat {
            terminal.line("")
            away.append(try learn(target, excluding: [here] + away))
        } while try terminal.confirm("Add another input?")

        terminal.heading("Test switching")
        terminal.line("Baton will briefly disconnect the monitor from this Mac.")
        terminal.line("When prompted, switch back to this Mac within 60 seconds.")
        guard try terminal.confirm("Start test?", defaultYes: true), running else { throw Failure("Setup cancelled.") }
        if profiles[target.uuid] != nil {
            profiles[target.uuid]?.needsSetup = true
            try control.store.save(profiles)
        }
        do {
            try control.disable(target, purpose: .setup) { running }
            try waitForReturn(target, here: here)
        } catch {
            if try control.store.recovery()[target.uuid] != nil {
                try restoreTest(target)
                terminal.success("Monitor restored")
            }
            throw error
        }
        try restoreTest(target)
        guard running else { throw Failure("Setup cancelled") }
        terminal.success("Test passed")
        profiles[target.uuid] = MonitorProfile(target: target, here: here, away: away)
        try control.store.save(profiles)
        terminal.success("Setup complete. Saved \(away.count + 1) inputs.")
    }

    private func waitForReturn(_ target: Identity, here: UInt16) throws {
        terminal.line("Use the monitor's input menu to switch back to this Mac now.")
        let start = now()
        let deadline = start + .seconds(60)
        let timeout = Failure("Couldn't detect this Mac within 60 seconds. Run baton setup to try again.")
        var matches = 0
        if !terminal.interactive { terminal.line("Waiting for this Mac…") }
        defer { terminal.clearProgress() }
        while matches < 2 {
            guard running else { throw Failure("Test cancelled. Run baton setup to try again.") }
            let current = now()
            guard current < deadline else { throw timeout }
            if terminal.interactive {
                let seconds = 60 - start.duration(to: current).components.seconds
                terminal.progress("Waiting… \(seconds)s remaining")
            }
            guard try control.offline(target) else { throw Failure("Desktop no longer disabled") }
            do {
                matches = try control.discovery.input(target) == here ? matches + 1 : 0
            } catch is Discovery.InputUnavailable {
                matches = 0
            }
            if matches < 2 { wait() }
        }
        guard now() <= deadline else { throw timeout }
        guard try control.offline(target) else { throw Failure("Return test failed") }
    }

    private func restoreTest(_ target: Identity) throws {
        do { try control.restore(target) }
        catch { throw Failure("Recovery pending for \(target.serial). Run baton stop. \(error)") }
    }

    struct Retired: Codable, Equatable {
        let profile: MonitorProfile?
        let recovery: Recovery
    }

    private func retire(_ target: Identity, profiles: [UUID: MonitorProfile], recovery: [UUID: Recovery]) throws {
        guard let record = recovery[target.uuid],
              !profiles.values.contains(where: { $0.target != target && $0.target.conflicts(with: target) }) else {
            throw Failure("Conflicting saved identities. Check the original connection.")
        }
        func checkAbsent() throws {
            let screens = try control.discovery.screens()
            guard !screens.isEmpty, !screens.contains(where: { $0.uuid == target.uuid }) else {
                throw Failure("Cannot verify the old UUID is absent. Try baton stop.")
            }
        }
        try checkAbsent()
        terminal.line("Old connection: \(target.logID)")
        guard try terminal.ask("Run aspace list and review it. Type reviewed when done.") == "reviewed",
              try terminal.ask("Is \(target.uuid) absent and no longer needed? Type retire to confirm.") == "retire",
              running else { throw Failure("Retirement cancelled") }
        try checkAbsent()
        let store = control.store
        var history: [Retired] = try store.load("history.json") ?? []
        let profile = profiles[target.uuid]
        if history.last?.recovery != record || (profile != nil && history.last?.profile != profile) {
            history.append(Retired(profile: profile, recovery: record))
            try store.save(history, "history.json")
        }
        if profile != nil { try store.save(profiles.filter { $0.key != target.uuid }) }
        try store.save(recovery.filter { $0.key != target.uuid })
        terminal.success("Retired the old connection. Run baton setup to add the replacement.")
    }
}
