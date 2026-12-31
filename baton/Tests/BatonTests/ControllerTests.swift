import Foundation
import Testing
@testable import BatonCore

@Test func setupStartsOneEligibleAgent() throws {
    let rig = Rig()
    let login = Login(boot: UUID(), session: 8)
    var starts = 0
    func finish(installed: Bool = true) throws {
        try Controller.afterSetup(rig.store, installed: installed, login: { login }) { starts += 1 }
    }
    try finish()
    var inactive = firstProfile
    inactive.needsSetup = true
    try rig.store.save([target.uuid: inactive])
    try finish()
    try rig.store.save([target.uuid: firstProfile])
    try finish(installed: false)
    try withExtendedLifetime(WriterLock(rig.store)) { try finish() }
    try rig.store.save(login, "stopped.json")
    try finish()
    #expect(starts == 0)
    try rig.store.clearStop()
    try finish()
    #expect(starts == 1)
}

@Test func agentStartup() throws {
    let rig = Rig()
    #expect(try rig.control.resume().isEmpty)
    #expect(rig.writes.isEmpty)
    var commands: [[String]] = []
    try Controller.startAgent { tool, args in
        #expect(tool == "/bin/launchctl")
        commands.append(args)
        return ""
    }
    #expect(commands == [["print", "gui/\(getuid())/local.baton"], ["start", "local.baton"]])
}

@Test(arguments: ["malformed", "identity", "equal"])
func invalidProfileNeedsSetup(scenario: String) throws {
    let rig = Rig()
    try rig.control.disable(target)
    let invalid = Identity(vendor: 10, model: 20, serial: "unknown", uuid: UUID())
    if scenario == "malformed" {
        try Data("{".utf8).write(to: rig.store.root.appending(path: "profile.json"))
    } else {
        let profile = MonitorProfile(target: scenario == "identity" ? invalid : target,
                                     here: 1, away: [scenario == "equal" ? 1 : 2])
        try rig.store.save(profile, "profile.json")
    }
    #expect(throws: Failure.self) { try rig.control.resume() }
    #expect(try rig.store.recovery().isEmpty)
    #expect(throws: Failure.self) { try rig.control.resume() }
    #expect(rig.writes == ["disable", "enable"])
}

@Test func invalidProfileDoesNotHideFailedRecovery() throws {
    let rig = Rig()
    try rig.control.disable(target)
    try rig.store.save(MonitorProfile(target: target, here: 1, away: [1]), "profile.json")
    rig.connected = false
    #expect(throws: Failure.self) { try rig.control.resume() }
    #expect(try rig.store.recovery()[target.uuid]?.state == .disabled)
    #expect(rig.writes == ["disable"])
}

@Test func monitoringWaitsForStatusReader() throws {
    let rig = Rig()
    try rig.store.prepare()
    let root = rig.store.root
    let fd = open(root.appending(path: "watcher.lock").path, O_CREAT | O_RDWR, 0o600)
    try #require(fd >= 0)
    defer { close(fd) }
    try #require(flock(fd, LOCK_SH) == 0)
    let started = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        let store = Store(root: root)
        started.signal()
        defer { finished.signal() }
        do {
            try withExtendedLifetime(Watcher.monitoringLock(store)) {
                let busy = try WriterLock.busy(store, name: "watcher.lock")
                #expect(busy)
            }
        } catch { Issue.record(error) }
    }
    try #require(started.wait(timeout: .now() + 2) == .success)
    #expect(finished.wait(timeout: .now() + .milliseconds(50)) == .timedOut)
    try #require(flock(fd, LOCK_UN) == 0)
    #expect(finished.wait(timeout: .now() + 2) == .success)
}

@Test func oneWriter() throws {
    let rig = Rig()
    try rig.control.disable(target)
    try withExtendedLifetime(WriterLock(rig.store)) { () throws -> Void in
        #expect(try WriterLock.busy(rig.store))
        #expect(throws: Failure.self) { try WriterLock(rig.store) }
        #expect(try WriterLock.busy(rig.store))
        #expect(throws: Failure.self) { try Watcher.start(rig.control, events: Events(), mode: .automatic) }
        #expect(rig.writes == ["disable"])
        try withExtendedLifetime(WriterLock(rig.store, name: "restore.lock")) { () throws -> Void in
            #expect(try WriterLock.busy(rig.store, name: "restore.lock"))
        }
    }
    #expect(try !WriterLock.busy(rig.store))
}

@Test(arguments: [1, 2]) func temporaryStartupFailure(count: Int) throws {
    let rig = Rig(multiple: true)
    let profiles = Dictionary(uniqueKeysWithValues: both.prefix(count).map { ($0.target.uuid, $0) })
    try rig.store.save(profiles)
    try rig.control.disable(target)
    var control = rig.control
    var fail = true
    control.discovery.run = { name, args in
        if fail { throw Failure("discovery timeout") }
        return try rig.tool(name, args)
    }
    let active = try Watcher.startup(control) { Login(boot: UUID(), session: 8) }
    #expect(active == profiles)
    let clock = ClockStub()
    let watcher = Watcher(profiles: active, mode: .automatic, control: control, now: { clock.time })
    watcher.submitRead = { [unowned watcher] _, work in watcher.perform(work) }
    watcher.submitWrite = { [unowned watcher] in watcher.perform($0) }
    watcher.poll()
    fail = false
    rig.inputs = ["1", "1"]
    rig[second].inputs = ["1", "1"]
    clock.time += .seconds(30)
    watcher.poll()
    #expect(!rig.on)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(rig.writes == ["disable", "enable"])
}

@Test func interruptedStartupRestoresAll() throws {
    let rig = Rig(multiple: true)
    try rig.store.save([target.uuid: firstProfile, second.uuid: both[1]])
    try rig.control.disable(target)
    try rig.control.disable(second)
    let events = Events()
    var control = rig.control
    control.discovery.run = { name, args in
        if !events.snapshot.stopped { events.change(stop: true) }
        return try rig.tool(name, args)
    }
    try Watcher.start(control, events: events, mode: .automatic) { Login(boot: UUID(), session: 8) }
    #expect(rig.on && rig[second].on)
    #expect(try rig.store.recovery().isEmpty)
    #expect(rig.reads.isEmpty)
}

@Test func legacyDefaultsOnlyForSingleObjects() throws {
    let rig = Rig()
    struct MissingFlag: Encodable {
        let target: Identity
        let here = 1
        let away = [2]
    }
    try rig.store.save([MissingFlag(target: target)], MonitorProfile.file)
    try rig.store.save([LegacyRecovery(target: target, state: .disabled)], Recovery.file)
    rig.on = false
    #expect(throws: Failure.self) { try MonitorProfile.load(rig.store) }
    #expect(throws: Failure.self) { try rig.store.recovery() }
    #expect(throws: Failure.self) { try rig.control.resume() }
    #expect(rig.writes.isEmpty)
}

@Test func crashRecovery() throws {
    let rig = Rig()
    try rig.store.save(LegacyRecovery(target: target, state: .pending), "recovery.json")
    rig.on = false
    #expect(throws: Failure.self) { try rig.control.resume() }
    rig.on = true
    #expect(try rig.control.resume().isEmpty)
    try rig.control.disable(target)
    #expect(try rig.control.resume().isEmpty)
    let profile = MonitorProfile(target: target, here: 1, away: [2])
    try rig.store.save(profile, "profile.json")
    try rig.control.disable(target)
    #expect(try rig.control.resume()[target.uuid] == profile)
    let events = Events()
    let clock = ClockStub()
    let watcher = simulated(rig, [profile], clock: clock, events: events)
    rig.inputs = ["1", "1", "2", "2"]
    watcher.poll(); clock.time += .seconds(2); watcher.poll()
    events.change(stop: true)
    watcher.poll(); watcher.poll()
    rig.on = false
    try rig.control.restore()
    #expect(rig.writes == ["disable", "enable", "disable", "enable"])
}

@Test func interruptedChanges() throws {
    let rig = Rig(multiple: true)
    try rig.store.save(LegacyProfile(target: target, here: 1, away: 2), MonitorProfile.file)
    try rig.store.save(LegacyRecovery(target: target, state: .disabled), Recovery.file)
    rig.on = false
    try rig.control.disable(second, purpose: .setup)
    #expect(try rig.control.resume()[target.uuid]?.away == [2])
    #expect(!rig.on && rig[second].on)
    try rig.control.disable(second)
    rig.connected = false
    #expect(throws: Failure.self) { try rig.control.restore() }
    #expect(rig[second].on)
    rig[second].on = false
    rig.connected = true
    try rig.control.restore()
    #expect(rig.on && !rig[second].on)
}

@Test func damagedSiblings() throws {
    let rig = Rig(multiple: true)
    let record = Recovery(target: target, state: .disabled, purpose: .watch)
    let valid = Recovery(target: second, state: .disabled, purpose: .watch)
    let bad = Identity(vendor: 0, model: 20, serial: "D45", uuid: UUID())
    try rig.store.save([record, record, valid, Recovery(target: bad, state: .disabled, purpose: .watch)], Recovery.file)
    rig.on = false
    rig[second].on = false
    let path = rig.store.root.appending(path: Recovery.file)
    let data = try Data(contentsOf: path)
    #expect(throws: Failure.self) { try rig.control.resume() }
    let issue = #expect(throws: Failure.self) { try rig.control.resume() }
    #expect(issue?.description.contains("verified online") == true)
    #expect(throws: Failure.self) { try rig.control.disable(second) }
    #expect(try Data(contentsOf: path) == data)
    try Data("[".utf8).write(to: path)
    #expect(throws: Failure.self) { try rig.control.resume() }
    #expect(throws: Failure.self) { try rig.control.restore() }
    #expect(throws: Failure.self) { try rig.control.disable(second) }
    #expect(rig.actions.map(\.uuid) == [second.uuid])
    #expect(try Data(contentsOf: path) == Data("[".utf8))
}

@Test func delayedAgent() throws {
    let rig = Rig()
    let login = Login(boot: UUID(), session: 11)
    try rig.store.save([target.uuid: MonitorProfile(target: target, here: 1, away: [2])])
    try rig.control.disable(target)
    #expect(try Watcher.startup(rig.control) { login }.count == 1)
    #expect(!rig.on)
    try Controller.stop(rig.control) { login }
    rig.inputs = ["2", "2"]
    let paused = try Watcher.startup(rig.control) { login }
    #expect(paused.isEmpty)
    #expect(rig.on && rig.inputs.count == 2)
    #expect(try Watcher.startup(rig.control) { Login(boot: login.boot, session: 12) }.count == 1)
    #expect(try Watcher.startup(rig.control) { throw Failure("unknown") }.isEmpty)
    var starts = 0
    try Controller.start(rig.store, login: { login }) {
        starts += 1
        try withExtendedLifetime(WriterLock(rig.store)) { () throws -> Void in
            let active = try Watcher.startup(rig.control) { login }
            #expect(active.count == 1)
        }
    }
    #expect(starts == 1)
    #expect(try !rig.store.stopped { login })
    try rig.control.disable(target)
    var control = rig.control
    control.store.beforeWrite = { name in
        if name == "stopped.json" {
            #expect(try WriterLock.busy(rig.store, name: "restore.lock"))
            throw Failure("disk full")
        }
    }
    #expect(throws: Failure.self) { try Controller.stop(control) { login } }
    #expect(rig.on)
}

@Test func backgroundStartPreservesStopOnFailure() throws {
    let rig = Rig()
    let login = Login(boot: UUID(), session: 11)
    try rig.store.save(login, "stopped.json")
    var attempts = 0
    func resume() throws {
        try Controller.start(rig.store, login: { login }) {
            attempts += 1
            throw Failure("Agent missing")
        }
    }
    try withExtendedLifetime(WriterLock(rig.store)) { try resume() }
    try withExtendedLifetime(WriterLock(rig.store, name: "restore.lock")) { () -> Void in
        #expect(throws: Failure.self) { try resume() }
    }
    #expect(attempts == 0)
    #expect(throws: Failure.self) { try resume() }
    #expect(attempts == 1)
    #expect(try rig.store.stopped { login })
    #expect(rig.writes.isEmpty)
}

@Test func statusShowsWhatEachMonitorIsDisplaying() throws {
    let rig = Rig(multiple: true)
    try rig.store.save([target.uuid: firstProfile, second.uuid: both[1]])
    try rig.control.disable(second)
    rig.inputs = ["1"]
    rig[second].inputs = ["2"]
    var lines: [String] = []
    try withExtendedLifetime(WriterLock(rig.store)) {
        #expect(Switching(rig.store, login: { Login(boot: UUID(), session: 8) }) == .stopped)
    }
    try withExtendedLifetime(WriterLock(rig.store, name: "watcher.lock")) {
        _ = try Controller.status(rig.control, login: { Login(boot: UUID(), session: 8) }) { lines.append($0) }
    }
    try #require(lines.count == 3)
    #expect(lines[0] == "Automatic switching: Running")
    #expect(lines[1].contains("Acer (Serial: A42)") && lines[1].contains("This Mac") && lines[1].contains("Connected"))
    #expect(lines[2].contains("Acer (Serial: B43)") && lines[2].contains("Another computer"))
    #expect(lines[2].contains("Disconnected by Baton"))
    #expect(lines.dropFirst().allSatisfy { $0.contains("In sync") && !$0.contains("Recovery") && !$0.contains("Setup") })
    #expect(rig.writes == ["disable"])
}

@Test func unreadableRecoveryIsNotReportedAsEmpty() throws {
    let rig = Rig()
    try rig.store.save([target.uuid: firstProfile])
    try Data("[".utf8).write(to: rig.store.root.appending(path: Recovery.file))
    var lines: [String] = []
    try Controller.status(rig.control, login: { Login(boot: UUID(), session: 8) }) { lines.append($0) }
    #expect(lines.contains { $0.contains("Connected") && $0.contains("Cannot verify recovery records") })
    #expect(!lines.contains { $0.contains("In sync") })
}

@Test func mixedStatusIsReadOnly() throws {
    let rig = Rig(multiple: true)
    let login = Login(boot: UUID(), session: 8)
    try rig.store.save(login, "stopped.json")
    try rig.store.save(LegacyProfile(target: target, here: 1, away: 2), MonitorProfile.file)
    try rig.store.save(LegacyRecovery(target: second, state: .disabled), Recovery.file)
    rig.inputs = ["2"]
    rig[second].on = false
    let files = [MonitorProfile.file, Recovery.file].map { rig.store.root.appending(path: $0) }
    let before = try files.map { try Data(contentsOf: $0) }
    var lines: [String] = []
    try Controller.status(rig.control, login: { login }) { lines.append($0) }
    #expect(lines[0].contains("Paused") && lines[0].contains("baton start"))
    #expect(lines[1].contains("Acer (Serial: A42)") && lines[1].contains("Another computer"))
    #expect(lines[1].contains("Connected") && lines[1].contains("Would disconnect when switching resumes"))
    #expect(lines[2].contains("Acer (Serial: B43)") && lines[2].contains("No saved setup") && lines[2].contains("read failed"))
    #expect(try files.map { try Data(contentsOf: $0) } == before)
    #expect(rig.writes.isEmpty)
}

@Test func stopSignals() {
    for number in [SIGINT, SIGTERM] {
        let events = Events()
        let sources = events.signals()
        kill(getpid(), number)
        let end = ContinuousClock.now + .seconds(2)
        while !events.snapshot.stopped && ContinuousClock.now < end { Thread.sleep(forTimeInterval: 0.01) }
        #expect(events.snapshot.stopped)
        sources.forEach { $0.cancel() }
        signal(number, SIG_DFL)
    }
}
