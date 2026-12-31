import Foundation
import Testing
@testable import BatonCore

extension Watcher {
    func perform(_ job: Job) { finish(job(control, now)) }
}

final class ClockStub { var time = ContinuousClock.now }

func simulated(_ rig: Rig, _ profiles: [MonitorProfile], mode: WatchMode = .automatic, clock: ClockStub = ClockStub(),
               events: Events = Events(), login: Login = Login(boot: UUID(), session: 8)) -> Watcher {
    let watcher = Watcher(profiles: Dictionary(uniqueKeysWithValues: profiles.map { ($0.target.uuid, $0) }),
                          mode: mode, control: rig.control, events: events, now: { clock.time }, login: { login })
    watcher.submitRead = { [unowned watcher] _, work in watcher.perform(work) }
    watcher.submitWrite = { [unowned watcher] in watcher.perform($0) }
    return watcher
}

let firstProfile = MonitorProfile(target: target, here: 1, away: [2, 3])
let both = [firstProfile, MonitorProfile(target: second, here: 1, away: [2])]

@Test func watchTracksStartAndStopDuringReadBackoff() throws {
    let rig = Rig()
    let login = Login(boot: UUID(), session: 8)
    try rig.store.save(login, "stopped.json")
    rig.inputs = ["1", "1", "1"]
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], mode: .preview, clock: clock, login: login)
    var lines: [String] = []
    watcher.report = { lines.append($0) }
    watcher.poll()
    #expect(lines.last?.contains("Paused") == true)
    try rig.store.clearStop()
    try withExtendedLifetime(WriterLock(rig.store, name: "watcher.lock")) {
        for _ in 0..<5 { clock.time += .seconds(2); watcher.poll() }
        let rows = lines.filter { $0.contains("Acer (Serial: A42)") }
        #expect(rows.count == 4)
        #expect(rows.count { $0.contains("Running") && $0.contains("This Mac") && $0.contains("In sync") } == 1)
        #expect(rows.count { $0.contains("Retrying input") } == 1)
        #expect(rows.last?.contains("read failed") == true)
    }
    try rig.store.save(login, "stopped.json")
    clock.time += .seconds(1)
    watcher.poll()
    #expect(lines.last?.contains("Automatic switching: Paused") == true)
    try rig.store.clearStop()
    try withExtendedLifetime(WriterLock(rig.store, name: "watcher.lock")) {
        clock.time += .seconds(1)
        watcher.poll()
        #expect(lines.last?.contains("Automatic switching: Running") == true)
    }
    #expect(rig.reads.count == 6 && rig.writes.isEmpty)
}

@Test func watchTranslatesEachMonitorsInputs() throws {
    let rig = Rig(multiple: true)
    let profiles = [MonitorProfile(target: target, here: 3855, away: [3867]),
                    MonitorProfile(target: second, here: 3867, away: [3855])]
    rig.inputs = ["3855", "3867", "3872"]
    rig[second].inputs = ["3855", "3855", "3855"]
    let clock = ClockStub()
    let preview = simulated(rig, profiles, mode: .preview, clock: clock)
    var lines: [String] = []
    preview.report = { lines.append($0) }
    for _ in 0..<3 { preview.poll(); clock.time += .seconds(2) }
    let header = try #require(lines.first { $0.contains("Mac desktop") })
    #expect(header.split(separator: " ") == ["Time", "Switching", "Monitor", "Showing", "Mac", "desktop", "Status"])
    let rows = lines.filter { $0.contains("Acer (Serial:") }
    #expect(rows.count == 5)
    #expect(rows.contains { $0.contains("A42") && $0.contains("This Mac") })
    #expect(rows.contains { $0.contains("A42") && $0.contains("Checking input change") })
    #expect(rows.contains { $0.contains("A42") && $0.contains("Unknown input (3872)") })
    #expect(rows.count { $0.contains("B43") && $0.contains("Another computer") } == 2)
    #expect(rig.reads.count == 6)
    #expect(rows.allSatisfy { !$0.contains("3855") && !$0.contains("3867") })
    #expect(rig.writes.isEmpty)
}

@Test func watchReportsReadFailureOnceUntilRecovery() {
    let rig = Rig()
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], mode: .preview, clock: clock)
    var lines: [String] = []
    watcher.report = { lines.append($0) }
    for _ in 0..<2 { watcher.poll(); clock.time += .seconds(2) }
    #expect(lines.count { $0.contains("Retrying input") } == 1)
    #expect(!lines.contains { $0.contains("read failed") })
    for _ in 0..<2 { watcher.poll(); clock.time += .seconds(30) }
    #expect(lines.count { $0.contains("read failed") } == 1)
    rig.inputs = ["1", "1"]
    for _ in 0..<3 { watcher.poll(); clock.time += .seconds(2) }
    #expect(lines.contains { $0.contains("In sync") })
    #expect(lines.last?.contains("Retrying input") == true)
    for _ in 0..<2 { watcher.poll(); clock.time += .seconds(2) }
    #expect(lines.count { $0.contains("read failed") } == 2)
    #expect(rig.reads.count == 9 && rig.writes.isEmpty)
}

@Test func watchCountsDownWithoutReportingNewReads() throws {
    let rig = Rig()
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], mode: .preview, clock: clock)
    var lines: [String] = []
    var footer: [String] = []
    watcher.report = { lines.append($0) }
    watcher.progress = { footer.append($0) }
    watcher.poll()
    for _ in 0..<2 { clock.time += .seconds(2); watcher.poll() }
    let start = try #require(footer.last)
    #expect(start.contains("Retrying in 30s"))
    let rows = lines.count
    clock.time += .milliseconds(500)
    watcher.poll()
    #expect(footer.last == start)
    clock.time += .milliseconds(5500)
    watcher.poll()
    #expect(footer.last == start.replacingOccurrences(of: "30s", with: "24s"))
    #expect(rig.reads.count == 3 && lines.count == rows)
    rig.inputs = ["1", "1"]
    clock.time += .seconds(24)
    watcher.poll()
    #expect(footer.last?.contains("Retrying") == false)
    #expect(lines.last?.contains("Checking input") == true)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(lines.last?.contains("In sync") == true)
}

@Test func unchangedReadAdvancesLastCheckedButCountdownDoesNot() throws {
    var table = WatchTable()
    var date = Date(timeIntervalSince1970: 0)
    table.date = { date }
    let start = ContinuousClock.now
    var lines: [String] = []
    var footer = ""
    func read() {
        table.show(target, name: "Acer", input: .unavailable, desktop: nil, status: "Retrying input") { lines.append($0) }
    }
    read()
    let rows = lines.count
    let first = try #require(lines.last).prefix(8)
    date.addTimeInterval(6)
    table.showProgress(now: start + .seconds(6), retryAt: start + .seconds(30)) { footer = $0 }
    #expect(footer.hasPrefix("Last checked: \(first) · Retrying in 24s"))
    date.addTimeInterval(24)
    read()
    table.showProgress(now: start + .seconds(30), retryAt: nil) { footer = $0 }
    #expect(lines.count == rows)
    #expect(!footer.hasPrefix("Last checked: \(first)"))
}

@Test func shutdownReportsOutstandingWrite() async {
    let events = Events()
    let watcher = Watcher(profiles: [target.uuid: firstProfile], mode: .automatic,
                          control: Rig().control, events: events)
    watcher.tracks[target.uuid]?.reading = true
    let (errors, sink) = AsyncStream<String>.makeStream()
    watcher.logError = { sink.yield($0) }
    let release = DispatchSemaphore(value: 0)
    watcher.enqueue(read: second.uuid) { _, _ in
        _ = release.wait(timeout: .now() + .seconds(3))
        return .read(second.uuid, .now, 0, .failure(Failure("read failed")))
    }
    watcher.enqueue { _, _ in
        events.change(stop: true)
        Thread.sleep(forTimeInterval: 0.2)
        let reading = Watcher.Reading(value: 2, desktop: Desktop(name: "Acer", online: true), recovery: nil)
        let decision = Watcher.Decision(start: .now, generation: 0, sequence: 0, reading: reading)
        return .write(target.uuid, decision, .failure(Failure("final write failed")))
    }
    await Watcher.Session(watcher: watcher).run()
    release.signal()
    sink.finish()
    var iterator = errors.makeAsyncIterator()
    let message = await iterator.next()
    #expect(message?.contains("final write failed") == true)
}

@Test func cancellationDoesNotWaitForBlockedRead() async {
    let (started, signal) = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    let task = Task {
        await Watcher.runRead {
            signal.yield(())
            _ = release.wait(timeout: .now() + .seconds(3))
            return .read(target.uuid, .now, 0, .failure(Failure("read failed")))
        }
    }
    var iterator = started.makeAsyncIterator()
    _ = await iterator.next()
    task.cancel()
    let result = await task.value
    release.signal()
    #expect(result == nil)
}

@Test(arguments: [1, 2]) func reconnectAfterMissedInput(misses: Int) throws {
    let rig = Rig()
    try rig.control.disable(target)
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    var errors: [String] = []
    watcher.logError = { errors.append($0) }
    rig.inputs = ["1"]
    watcher.poll()
    for _ in 0..<misses { clock.time += .seconds(2); watcher.poll() }
    rig.inputs = ["1", "1"]
    clock.time += .seconds(2)
    watcher.poll()
    #expect(!rig.on)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(rig.writes == ["disable", "enable"])
    #expect(errors.isEmpty)
}

@Test func interruptedReads() {
    let rig = Rig()
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    var errors: [String] = []
    watcher.logError = { errors.append($0) }
    for _ in 0..<2 { watcher.poll(); clock.time += .seconds(2) }
    #expect(errors.isEmpty)
    watcher.poll()
    clock.time += .seconds(29)
    watcher.poll()
    #expect(errors.count == 1 && errors.first?.contains("read failed") == true)
    #expect(rig.reads.count == 3)
    rig.inputs = ["2"]
    clock.time += .seconds(1)
    watcher.poll()
    #expect(watcher.tracks[target.uuid]?.lastIssue == nil)
    #expect(rig.writes.isEmpty)
}

@Test func staleInputAfterTwoMissesBacksOff() {
    let rig = Rig()
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    for _ in 0..<2 { watcher.poll(); clock.time += .seconds(2) }
    rig.inputs = ["2", "2", "2"]
    rig.readHook = { clock.time += .seconds(6) }
    watcher.poll()
    rig.readHook = {}
    clock.time += .seconds(29)
    watcher.poll()
    #expect(rig.reads.count == 3)
    clock.time += .seconds(1)
    watcher.poll()
    #expect(rig.reads.count == 4 && rig.writes.isEmpty)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(rig.writes == ["disable"])
}

@Test func wakeResetsInputBackoff() {
    let rig = Rig()
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    for _ in 0..<3 { watcher.poll(); clock.time += .seconds(2) }
    watcher.events.change(sleeping: true)
    watcher.poll()
    watcher.events.change(sleeping: false)
    watcher.poll()
    #expect(rig.reads.count == 4)
    rig.inputs = ["2", "2"]
    for _ in 0..<2 { clock.time += .seconds(2); watcher.poll() }
    #expect(rig.writes == ["disable"])
}

@Test func missingMonitorDoesNotDelayOtherDisplays() {
    let rig = Rig(multiple: true)
    rig.connected = false
    rig[second].inputs = ["2", "2", "1", "1"]
    let clock = ClockStub()
    let watcher = simulated(rig, both, clock: clock)
    watcher.poll()
    rig.connected = true
    rig.inputs = ["1"]
    for _ in 0..<3 { clock.time += .seconds(2); watcher.poll() }
    #expect(rig.writes == ["disable", "enable"])
    #expect(!rig.reads.contains(target.serial))
    clock.time += .seconds(24)
    watcher.poll()
    #expect(rig.reads.contains(target.serial))
}

@Test func separateReports() throws {
    let rig = Rig(multiple: true)
    let clock = ClockStub()
    var errors: [String] = []
    let watcher = simulated(rig, both, clock: clock)
    watcher.logError = { errors.append($0) }
    for _ in 0..<2 { watcher.poll(); clock.time += .seconds(2) }
    watcher.poll(); clock.time += .seconds(30); watcher.poll()
    #expect(errors.count == 2 && errors[0] != errors[1])
    try rig.store.save(LegacyRecovery(target: second, state: .disabled), Recovery.file)
    let file = rig.store.root.appending(path: Recovery.file)
    let original = try Data(contentsOf: file)
    rig.inputs = ["3", "3"]
    rig[second].on = false
    rig[second].inputs = ["1", "1"]
    var lines: [String] = []
    let preview = simulated(rig, both, mode: .preview, clock: clock)
    preview.report = { lines.append($0) }
    preview.poll(); clock.time += .seconds(2); preview.poll()
    #expect(lines.contains { $0.contains("Acer (Serial: A42)") && $0.contains("Would disconnect") })
    #expect(lines.contains { $0.contains("Acer (Serial: B43)") && $0.contains("Would reconnect") })
    #expect(try Data(contentsOf: file) == original)
    #expect(rig.writes.isEmpty)
}

@Test(arguments: [[6939, 6927], [3855, 3867], [17, 18]])
func switches(pair: [UInt16]) {
    let rig = Rig()
    let profile = MonitorProfile(target: target, here: pair[0], away: [pair[1]])
    let away = String(pair[1]), here = String(profile.here)
    rig.inputs = [away, away, away, here, here, here]
    let clock = ClockStub()
    let watcher = simulated(rig, [profile], clock: clock)
    for _ in 0..<6 { watcher.poll(); clock.time += .seconds(2) }
    #expect(rig.writes == ["disable", "enable"])
    var messages: [String] = []
    rig.inputs = [away, away]
    let preview = simulated(rig, [profile], mode: .preview, clock: clock)
    preview.report = { messages.append($0) }
    preview.poll(); clock.time += .seconds(2); preview.poll()
    #expect(messages.last?.contains("Would disconnect") == true)
    #expect(messages.allSatisfy { !$0.contains("(\(away))") && !$0.contains("input=") })
    #expect(rig.writes.count == 2)
}

@Test(arguments: ["closed", "unknown", "inactive"])
func unsafePreviewHolds(scenario: String) throws {
    let rig = Rig()
    rig.inputs = ["2", "2", "2", "2"]
    if scenario == "closed" { rig.open = false }
    if scenario == "unknown" { rig.open = nil }
    if scenario == "inactive" { rig[internalDisplay].active = false }
    var messages: [String] = []
    let clock = ClockStub()
    let preview = simulated(rig, [firstProfile], mode: .preview, clock: clock)
    preview.report = { messages.append($0) }
    for _ in 0..<4 { preview.poll(); clock.time += .seconds(2) }
    #expect(messages.count { $0.contains("Checking input") } == 1)
    #expect(messages.count { $0.contains("Blocked:") } == 1)
    let decision = try #require(messages.last)
    #expect(decision.contains("Another computer") && decision.contains("Blocked:"))
    #expect(decision.contains(scenario == "inactive" ? "built-in" : "lid"))
    #expect(rig.writes.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: rig.store.root.path))
}

@Test func freshSamples() {
    let rig = Rig()
    let clock = ClockStub()
    let events = Events()
    let watcher = simulated(rig, [firstProfile], clock: clock, events: events)
    rig.inputs = ["2", "3", "2", "4"] + Array(repeating: "3", count: 10)
    for _ in 0..<5 { watcher.poll(); clock.time += .seconds(2) }
    clock.time += .seconds(6)
    watcher.poll()
    rig.readHook = { events.change(sleeping: true) }
    clock.time += .seconds(2)
    watcher.poll(); watcher.poll()
    rig.readHook = {}
    events.change(sleeping: false)
    watcher.poll()
    rig.connected = false
    clock.time += .seconds(2)
    watcher.poll()
    rig.connected = true
    watcher.poll()
    events.change()
    watcher.poll()
    #expect(rig.writes.isEmpty)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(rig.writes == ["disable"])
}

@Test func twoSlowDisplays() {
    let rig = Rig(multiple: true)
    rig.inputs = ["2", "2"]
    rig[second].inputs = ["2", "2"]
    let clock = ClockStub()
    let watcher = simulated(rig, both, clock: clock)
    var jobs: [UUID: Watcher.Job] = [:]
    watcher.submitRead = { id, work in
        #expect(jobs[id] == nil)
        jobs[id] = work
    }
    watcher.poll()
    for _ in 0..<2 {
        #expect(jobs.count == 2)
        clock.time += .milliseconds(2700)
        jobs.values.forEach(watcher.perform)
        jobs.removeAll()
        watcher.poll()
    }
    #expect(!rig.on && !rig[second].on)
    jobs.removeAll()
}

@Test func slowFailuresDoNotBlock() {
    let rig = Rig(multiple: true)
    rig.inputs = ["2", "2", "1", "1"]
    let clock = ClockStub()
    let watcher = simulated(rig, both, clock: clock)
    var slow: Watcher.Job?
    watcher.submitRead = { id, work in
        if id == second.uuid { slow = work } else { watcher.perform(work) }
    }
    for expected in [false, true] {
        watcher.poll()
        clock.time += .seconds(2)
        watcher.poll()
        #expect(rig.on == expected)
        clock.time += .seconds(2)
        if let slow { watcher.perform(slow) }
        slow = nil
        watcher.poll()
        clock.time += .seconds(30)
        if !expected { rig.inputs = ["1", "1"] }
    }
    #expect(rig.reads.filter { $0 == second.serial }.count == 2)
}

@Test func lateWriteNeedsFreshPair() {
    let rig = Rig()
    rig.inputs = Array(repeating: "2", count: 4)
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    var jobs: [Watcher.Job] = []
    watcher.submitWrite = { jobs.append($0) }
    watcher.poll(); clock.time += .seconds(2); watcher.poll()
    clock.time += .seconds(6)
    watcher.perform(jobs.removeFirst())
    watcher.poll()
    #expect(jobs.isEmpty && rig.on)
    clock.time += .seconds(2)
    watcher.poll()
    watcher.perform(jobs.removeFirst())
    #expect(!rig.on)
}

@Test func undrainedSampleInvalidatesWrite() throws {
    let rig = Rig()
    rig.inputs = ["2", "2", "1", "2", "2"]
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    var reads: [Watcher.Job] = [], writes: [Watcher.Job] = []
    watcher.submitRead = { _, work in reads.append(work) }
    watcher.submitWrite = { writes.append($0) }
    watcher.poll()
    for _ in 0..<2 {
        clock.time += .milliseconds(2700)
        watcher.perform(reads.removeFirst())
        watcher.poll()
    }
    try #require(reads.count == 1 && writes.count == 1)
    watcher.perform(reads.removeFirst())
    watcher.perform(writes.removeFirst())
    #expect(rig.writes.isEmpty)
    watcher.submitRead = { [unowned watcher] _, work in watcher.perform(work) }
    watcher.submitWrite = { [unowned watcher] in watcher.perform($0) }
    clock.time += .seconds(2)
    watcher.poll()
    #expect(rig.writes.isEmpty)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(rig.writes == ["disable"])
}

@Test func manualEnableEndsOwnershipWithoutInput() throws {
    let rig = Rig()
    try rig.control.disable(target)
    rig.on = true
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    watcher.poll()
    #expect(try rig.store.recovery().isEmpty)
    #expect(rig.reads.isEmpty)
    rig.on = false
    rig.inputs = ["1", "1"]
    for _ in 0..<2 { clock.time += .seconds(30); watcher.poll() }
    try rig.control.restore()
    #expect(rig.writes == ["disable"])
}

@Test(arguments: [false, true]) func delayedCleanupCannotReclaimManualDisconnect(reconfigure: Bool) throws {
    let rig = Rig(multiple: true)
    try rig.control.disable(target)
    let clock = ClockStub()
    let watcher = simulated(rig, both, clock: clock)
    var jobs: [Watcher.Job] = []
    watcher.submitWrite = { jobs.append($0) }
    rig.inputs = ["2", "2"]
    rig[second].inputs = ["2", "2", "2"]
    watcher.poll(); clock.time += .seconds(2); watcher.poll()
    try #require(jobs.count == 1)
    rig.on = true
    clock.time += .seconds(2)
    watcher.poll()
    #expect(jobs.count == 1)
    rig.on = false
    if reconfigure { watcher.events.change() }
    watcher.perform(jobs.removeFirst())
    watcher.poll()
    try #require(jobs.count == 1)
    watcher.perform(jobs.removeFirst())
    watcher.poll()
    #expect(try rig.store.recovery()[target.uuid] == nil)
    rig.inputs = ["1", "1"]
    for _ in 0..<2 { clock.time += .seconds(30); watcher.poll() }
    try rig.control.restore()
    #expect(!rig.on)
    #expect(rig.actions.filter { $0.uuid == target.uuid }.map(\.command) == ["disable"])
}

@Test func failedPreviewShowsDesktopState() throws {
    let rig = Rig(multiple: true)
    try rig.control.disable(second)
    let watcher = simulated(rig, both, mode: .preview)
    var output: [String] = []
    watcher.report = { output.append($0) }
    watcher.poll()
    let rows = output.filter { $0.contains("(Serial:") }
    #expect(rows.count == 2)
    #expect(rows.contains { $0.contains("Acer (Serial: A42)") && $0.contains("Connected") })
    #expect(rows.contains { $0.contains("Acer (Serial: B43)") && $0.contains("Disconnected") })
    #expect(rows.allSatisfy { $0.contains("Unavailable") && $0.contains("Retrying input") })
    #expect(rig.writes == ["disable"])
}

@Test func wakeDiscardsInFlightRead() {
    let rig = Rig()
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    rig.inputs = ["2", "2", "2", "2"]
    watcher.poll()
    clock.time += .seconds(2)
    rig.readHook = { [events = watcher.events] in events.change(sleeping: true) }
    watcher.poll()
    rig.readHook = {}
    watcher.events.change(sleeping: false)
    watcher.poll()
    #expect(rig.on)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(!rig.on)
}

@Test func wakeRestoresAfterFreshLocalPair() throws {
    let rig = Rig()
    try rig.control.disable(target)
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    rig.inputs = ["1", "1", "1"]
    watcher.poll()
    watcher.events.change(sleeping: true)
    clock.time += .seconds(2)
    watcher.poll()
    watcher.events.change(sleeping: false)
    watcher.poll()
    #expect(!rig.on)
    clock.time += .seconds(2)
    watcher.poll()
    #expect(rig.on)
    #expect(try rig.store.recovery().isEmpty)
}

@Test func changedIdentityRequiresSetup() {
    let rig = Rig()
    let clock = ClockStub()
    let watcher = simulated(rig, [firstProfile], clock: clock)
    var errors: [String] = []
    watcher.logError = { errors.append($0) }
    rig.inputs = ["2", "2", "2"]
    watcher.poll()
    let replacement = Identity(vendor: 10, model: 20, serial: target.serial, uuid: UUID())
    rig.connected = false
    rig.displays.append(Rig.Display(replacement, 3))
    watcher.events.change()
    watcher.poll()
    clock.time += .seconds(30)
    watcher.poll()
    #expect(errors.count == 1 && errors[0].contains("baton setup"))
    #expect(rig.reads.count == 1 && rig.writes.isEmpty)
}

@Test(arguments: [false, true]) func previewClearsOnlineRecoveryOnlyInMemory(slow: Bool) throws {
    let rig = Rig()
    try rig.store.save(LegacyRecovery(target: target, state: .disabled), Recovery.file)
    let path = rig.store.root.appending(path: Recovery.file)
    let before = try Data(contentsOf: path)
    let clock = ClockStub()
    let preview = simulated(rig, [firstProfile], mode: .preview, clock: clock)
    var lines: [String] = []
    preview.report = { lines.append($0) }
    rig.inputs = ["1", "2", "2"]
    var pending: [Watcher.Job] = []
    if slow { preview.submitRead = { _, work in pending.append(work) } }
    for _ in 0..<3 {
        preview.poll()
        if slow {
            try #require(pending.count == 1)
            clock.time += .milliseconds(2700)
            preview.perform(pending.removeFirst())
            preview.poll()
        } else { clock.time += .seconds(2) }
    }
    pending.removeAll()
    #expect(lines.count(where: { $0.contains("Desktop connection verified") }) == 1)
    #expect(lines.last?.contains("Would disconnect") == true)
    #expect(try Data(contentsOf: path) == before)
    #expect(rig.writes.isEmpty)
}

@Test func previewSwitchAndHold() {
    let rig = Rig(multiple: true)
    rig.inputs = ["2", "2"]
    rig[second].inputs = ["1", "1"]
    let clock = ClockStub()
    let watcher = simulated(rig, both, mode: .preview, clock: clock)
    var lines: [String] = []
    watcher.report = { lines.append($0) }
    watcher.poll(); clock.time += .seconds(2); watcher.poll()
    #expect(lines.contains { $0.contains(target.serial) && $0.contains("Would disconnect") })
    #expect(lines.contains { $0.contains(second.serial) && $0.contains("In sync") })
    #expect(rig.writes.isEmpty)
}

@Test func sessionPrioritizesReconnectDuringPoll() async throws {
    let rig = Rig(multiple: true)
    try rig.control.disable(second)
    rig.inputs = ["2", "2"]
    rig[second].inputs = ["1", "1"]
    let clock = ClockStub()
    let watcher = simulated(rig, both, clock: clock)
    watcher.poll()
    clock.time += .seconds(2)
    var reconnect: Watcher.Job?
    watcher.submitRead = { [unowned watcher] id, job in
        if id == second.uuid { reconnect = job }
        else { watcher.perform(job) }
    }
    watcher.submitWrite = { _ in Issue.record("Unexpected write before session start") }
    watcher.tracks[target.uuid]?.next = clock.time + .seconds(1)
    watcher.poll()
    let job = try #require(reconnect)
    clock.time += .seconds(1)
    watcher.submitRead = { [unowned watcher] _, disconnect in
        watcher.perform(disconnect)
        watcher.perform(job)
    }
    watcher.submitWrite = { [unowned watcher] first in
        watcher.perform(first)
        #expect(rig[second].on && rig.on)
        watcher.events.change(stop: true)
        watcher.submitWrite = { _ in }
    }
    await Watcher.Session(watcher: watcher).run()
}

@Test(arguments: [true, false]) func restoreFirst(close: Bool) throws {
    let rig = Rig(multiple: true)
    try rig.control.disable(second)
    rig.inputs = ["2", "2"]
    rig[second].inputs = ["1", "1"]
    let clock = ClockStub()
    let watcher = simulated(rig, both, clock: clock)
    var jobs: [Watcher.Job] = []
    watcher.submitWrite = { jobs.append($0) }
    watcher.poll(); clock.time += .seconds(2); watcher.poll()
    #expect(jobs.count == 1)
    watcher.perform(jobs.removeFirst())
    #expect(rig[second].on)
    rig.open = !close
    watcher.poll()
    watcher.perform(jobs.removeFirst())
    #expect(rig.on == close)
}
