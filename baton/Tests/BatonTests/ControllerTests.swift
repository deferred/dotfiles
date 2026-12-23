import Foundation
import Testing
@testable import BatonCore

@Test func agentStartup() throws {
    let rig = Rig()
    #expect(try rig.control.resume() == nil)
    #expect(rig.writes.isEmpty)
    var starts = 0
    try Controller.startAgent { tool, args in
        #expect(tool == "/bin/launchctl")
        #expect(args == ["kickstart", "gui/\(getuid())/local.baton"])
        starts += 1
        return ""
    }
    #expect(starts == 1)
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
                                     here: 1, away: scenario == "equal" ? 1 : 2)
        try rig.store.save(profile, "profile.json")
    }
    #expect(try rig.control.resume() == nil)
    #expect(try rig.store.recovery() == nil)
    #expect(try rig.control.resume() == nil)
    #expect(rig.writes == ["disable", "enable"])
}

@Test func invalidProfileDoesNotHideFailedRecovery() throws {
    let rig = Rig()
    try rig.control.disable(target)
    try rig.store.save(MonitorProfile(target: target, here: 1, away: 1), "profile.json")
    rig.connected = false
    #expect(throws: Failure.self) { try rig.control.resume() }
    #expect(try rig.store.recovery()?.state == .disabled)
    #expect(rig.writes == ["disable"])
}

@Test func oneWriter() throws {
    let rig = Rig()
    try withExtendedLifetime(WriterLock(rig.store)) { () throws -> Void in
        #expect(try WriterLock.busy(rig.store))
        #expect(throws: Failure.self) { try WriterLock(rig.store) }
        try withExtendedLifetime(WriterLock(rig.store, name: "restore.lock")) { () throws -> Void in
            #expect(try WriterLock.busy(rig.store, name: "restore.lock"))
        }
    }
    #expect(try !WriterLock.busy(rig.store))
}

@Test func crashRecovery() throws {
    let rig = Rig()
    try rig.store.save(Recovery(target: target, state: .pending), "recovery.json")
    rig.on = false
    #expect(throws: Failure.self) { try rig.control.resume() }
    rig.on = true
    #expect(try rig.control.resume() == nil)
    try rig.control.disable(target)
    #expect(try rig.control.resume() == nil)
    let profile = MonitorProfile(target: target, here: 1, away: 2)
    try rig.store.save(profile, "profile.json")
    try rig.control.disable(target)
    #expect(try rig.control.resume() == profile)
    let events = Events()
    var watcher = Watcher(profile: profile, apply: true, control: rig.control, events: events)
    rig.inputs = ["1", "1", "2", "2"]
    watcher.poll(); watcher.poll()
    events.change(stop: true)
    watcher.poll(); watcher.poll()
    rig.on = false
    try rig.control.restore()
    #expect(rig.writes == ["disable", "enable", "disable", "enable"])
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
