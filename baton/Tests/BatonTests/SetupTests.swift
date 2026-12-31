import Foundation
import Testing
@testable import BatonCore

private func scripted(_ control: DisplayControl, _ answers: [String], write: @escaping (String) -> Void = { _ in }) -> Setup {
    let pipe = Pipe()
    pipe.fileHandleForWriting.write(Data(answers.map { $0 + "\n" }.joined().utf8))
    pipe.fileHandleForWriting.closeFile()
    let terminal = SetupTerminal(input: pipe.fileHandleForReading, write: write, interactive: false)
    return Setup(control: control, terminal: terminal, wait: {})
}

private func twoMonitors(_ rig: Rig, serial: String = "B43") -> DisplayControl {
    let other = Screen(id: 3, uuid: UUID(), builtin: false, active: true)
    let row = direct.replacingOccurrences(of: "A42", with: serial).replacingOccurrences(of: "Acer", with: "LG")
    let online = row + "\n - Display ID: 3\n - System UUID: \(other.uuid)"
    var control = rig.control
    control.discovery.run = { name, args in
        let output = try rig.tool(name, args)
        guard args.starts(with: ["display", "list"]) else { return output }
        return (args.contains("all") ? row : online) + "\n" + output
    }
    control.discovery.screens = { [panel, other] + (rig.on ? [external] : []) }
    return control
}

@Test(arguments: ["\r", "\u{1b}[B\r", "\u{1b}[B\u{1b}[A\r", "\u{4}"])
func arrowMenuRestoresTerminal(keys: String) throws {
    var master: Int32 = -1
    var slave: Int32 = -1
    try #require(openpty(&master, &slave, nil, nil, nil) == 0)
    defer { close(master); close(slave) }
    var original = termios()
    try #require(tcgetattr(slave, &original) == 0)
    let deadline = ContinuousClock.now + .seconds(2)
    var sent = false
    let terminal = SetupTerminal(input: FileHandle(fileDescriptor: slave), write: { text in
        if !sent, text.contains("Ctrl+C") {
            sent = true
            FileHandle(fileDescriptor: master).write(Data(keys.utf8))
        }
    }, interactive: true, color: false, running: { .now < deadline })
    let choices = ["Update inputs", "Remove configuration"]
    if keys == "\u{4}" {
        #expect(throws: Failure.self) { try terminal.menu(choices) }
    } else {
        #expect(try terminal.menu(choices) == (keys == "\u{1b}[B\r" ? 1 : 0))
    }
    #expect(sent)
    var restored = termios()
    try #require(tcgetattr(slave, &restored) == 0)
    #expect(restored.c_lflag == original.c_lflag)
}

@Test func selectsSecondMonitor() throws {
    let rig = Rig()
    rig.inputs = ["17", "17", "18", "18", "17", "17"]
    var output = ""
    let setup = scripted(twoMonitors(rig), ["2", "", "", "", "y"]) { output += $0 }
    try setup.run()
    #expect(output.contains("1. LG (Serial: B43)"))
    #expect(output.contains("2. Acer (Serial: A42)"))
    #expect(output.contains("\nAcer (Serial: A42)\n"))
    #expect(!output.contains("\u{1b}"))
    #expect(rig.writes == ["disable", "enable"])
    #expect(try MonitorProfile.load(rig.store)[target.uuid]?.target == target)
}

@Test func invalidSelectionThenEOF() throws {
    let rig = Rig(multiple: true)
    let old = MonitorProfile(target: target, here: 1, away: [2])
    try rig.store.save(old, "profile.json")
    var output = ""
    let setup = scripted(rig.control, ["0", "4", "invalid"]) { output += $0 }
    #expect(throws: Failure.self) { try setup.run() }
    #expect(output.components(separatedBy: "Choose a number").count == 5)
    #expect(rig.reads.isEmpty)
    #expect(rig.writes.isEmpty)
    #expect(try MonitorProfile.load(rig.store)[target.uuid] == old)
}

@Test func reportsRejectedMonitorBeforeLearning() throws {
    let rig = Rig()
    rig.inputs = ["17", "17", "18", "18", "17", "17"]
    var output = ""
    let setup = scripted(twoMonitors(rig, serial: "0000"), ["", "", "", "yes"]) { output += $0 }
    try setup.run()
    #expect(output.hasPrefix("Skipping LG: missing or invalid serial"))
    #expect(!output.contains("Choose a number"))
    #expect(try MonitorProfile.load(rig.store)[target.uuid]?.target == target)
}

@Test(arguments: ["success", "unstable", "equal", "cancel", "timeout", "read", "restore", "decline"])
func learnsOnlyAfterRecovery(scenario: String) throws {
    let rig = Rig()
    let old = MonitorProfile(target: target, here: 1, away: [2])
    try rig.store.save(old, "profile.json")
    rig.inputs = ["17", "17", "18", "18", "18", "17", "17"]
    if scenario == "unstable" { rig.inputs[1] = "19" }
    if scenario == "equal" { rig.inputs[2...3] = ["17", "17"] }
    if scenario == "read" { rig.inputs[4] = "65536" }
    var output = ""
    var setup = scripted(rig.control, ["", "", "", "", scenario == "decline" ? "n" : ""]) { output += $0 }
    var time = ContinuousClock.now
    let events = setup.events
    setup.now = { time }
    setup.wait = {
        time += .seconds(scenario == "timeout" ? 61 : 1)
        if !rig.on && scenario == "cancel" { events.change(stop: true) }
        if !rig.on && scenario == "restore" { rig.connected = false }
    }
    if scenario == "success" {
        try setup.run()
        #expect(output.contains("Test passed"))
        #expect(output.contains("Setup complete. Saved 2 inputs."))
        #expect(try MonitorProfile.load(rig.store)[target.uuid] == MonitorProfile(target: target, here: 17, away: [18]))
    } else {
        let error = try #require(throws: Failure.self) { try setup.run() }
        #expect(!output.contains("Setup complete"))
        #expect(!output.contains("Test passed"))
        if scenario == "decline" { #expect(rig.writes.isEmpty) }
        if scenario == "restore" { #expect(!output.contains("Monitor restored")) }
        if scenario == "timeout" {
            #expect(error.description.contains("60 seconds"))
            #expect(output.contains("Monitor restored"))
        }
        var expected = old
        expected.needsSetup = !["unstable", "equal", "decline"].contains(scenario)
        #expect(try MonitorProfile.load(rig.store)[target.uuid] == expected)
    }
    if scenario == "restore" { #expect(try rig.store.recovery()[target.uuid]?.state == .disabled) }
    else { #expect(rig.on) }
}

@Test func retriesOnlyTheCurrentStep() throws {
    let rig = Rig()
    rig.inputs = ["1", "1", "2", "3", "1", "1", "2", "2", "1", "1"]
    var output = ""
    let setup = scripted(rig.control, ["", "", "", "", "oops", "", "Y"]) { output += $0 }
    try setup.run()
    #expect(output.contains("input changed"))
    #expect(output.contains("already added"))
    #expect(output.contains("Enter y or n"))
    #expect(rig.writes == ["disable", "enable"])
    #expect(try MonitorProfile.load(rig.store)[target.uuid] == MonitorProfile(target: target, here: 1, away: [2]))
}

@Test(arguments: [true, false]) func returnInputUnavailable(recovers: Bool) throws {
    let rig = Rig()
    try rig.store.save([target.uuid: firstProfile])
    rig.inputs = ["17", "17", "18", "18", "17", "17", "17"]
    var control = rig.control
    var attempts = 0
    control.discovery.run = { name, args in
        if !rig.on && args.last == "input" {
            attempts += 1
            if !recovers || attempts == 1 || attempts == 3 { throw Failure("get input failed (exit 1)") }
        }
        return try rig.tool(name, args)
    }
    var output = ""
    var setup = scripted(control, ["", "", "", "", "y"]) { output += $0 }
    setup.terminal.interactive = true
    setup.terminal.color = false
    var time = ContinuousClock.now
    setup.now = { time }
    setup.wait = { time += .seconds(1) }
    if recovers {
        try setup.run()
        #expect(attempts == 5)
        #expect(!output.contains("Retrying"))
        #expect(output.contains("60s remaining"))
        #expect(output.contains("59s remaining"))
        #expect(output.contains("56s remaining"))
        #expect(try MonitorProfile.load(rig.store)[target.uuid]?.here == 17)
    } else {
        #expect(throws: Failure.self) { try setup.run() }
        #expect(attempts == 60)
        #expect(try MonitorProfile.load(rig.store)[target.uuid]?.needsSetup == true)
    }
    #expect(rig.writes == ["disable", "enable"])
    #expect(try rig.store.recovery().isEmpty)
}

@Test func unresolvedRecoveryBlocksRemoval() throws {
    let rig = Rig()
    try rig.store.save([target.uuid: firstProfile])
    try rig.control.disable(target)
    let before = try rig.store.recovery()
    rig.connected = false
    let failure = #expect(throws: Failure.self) { try scripted(rig.control, [""]).run() }
    #expect(failure?.description.contains("baton stop") == true)
    #expect(try MonitorProfile.load(rig.store) == [target.uuid: firstProfile])
    #expect(try rig.store.recovery() == before)
    #expect(rig.writes == ["disable"])
}

@Test func addAndRemove() throws {
    let rig = Rig(multiple: true)
    try rig.store.save([target.uuid: firstProfile])
    rig[second].inputs = ["1", "1", "2", "2", "2", "2"]
    let answers = ["2", "", "", "y", "", "", "y"]
    #expect(throws: Failure.self) { try scripted(rig.control, answers).run() }
    #expect(rig.writes.isEmpty)
    rig[second].inputs = ["1", "1", "2", "2", "3", "3", "1", "1"]
    try scripted(rig.control, answers).run()
    let saved = try MonitorProfile.load(rig.store)
    #expect(saved[second.uuid]?.away == [2, 3])
    #expect(saved[target.uuid] == firstProfile)
    rig[second].connected = false
    #expect(throws: Failure.self) { try scripted(rig.control, ["3", ""]).run() }
    #expect(try MonitorProfile.load(rig.store) == saved)
    try scripted(rig.control, ["3", "yes"]).run()
    #expect(try MonitorProfile.load(rig.store) == [target.uuid: firstProfile])
    #expect(rig.actions.map(\.uuid) == [second.uuid, second.uuid])
}

@Test func removalRequiresConsentEvenWhenDiscoveryFails() throws {
    let rig = Rig()
    try rig.store.save([target.uuid: firstProfile])
    #expect(throws: Failure.self) { try scripted(rig.control, ["2", ""]).run() }
    #expect(try MonitorProfile.load(rig.store) == [target.uuid: firstProfile])
    var control = rig.control
    control.discovery.run = { _, _ in throw Failure("Cannot list monitors") }
    #expect(throws: Failure.self) { try scripted(control, [""]).run() }
    #expect(try MonitorProfile.load(rig.store) == [target.uuid: firstProfile])
    try scripted(control, ["y"]).run()
    #expect(try MonitorProfile.load(rig.store).isEmpty)
    #expect(rig.writes.isEmpty)
}

@Test(arguments: [true, false]) func interruptedTest(update: Bool) throws {
    let rig = Rig(multiple: true)
    var profiles = [second.uuid: both[1]]
    if update { profiles[target.uuid] = firstProfile }
    try rig.store.save(profiles)
    if update { profiles[target.uuid]?.needsSetup = true }
    rig.inputs = ["2", "2", "1", "1", "2", "2"]
    var control = rig.control
    control.store.beforeWrite = { name in
        if name == MonitorProfile.file && rig.writes.last == "enable" { throw Failure("crash after restore") }
    }
    rig.readHook = { [unowned rig] in
        if !rig.on {
            do {
                #expect(try MonitorProfile.load(rig.store) == profiles)
                #expect(try rig.store.recovery()[target.uuid]?.purpose == .setup)
            } catch { Issue.record(error) }
        }
    }
    let answers = ["1"] + (update ? [""] : []) + ["", "", "", "y"]
    #expect(throws: Failure.self) { try scripted(control, answers).run() }
    #expect(rig.writes == ["disable", "enable"])
    #expect(try MonitorProfile.load(rig.store) == profiles)
    try rig.control.disable(target, purpose: .setup)
    #expect(try rig.control.resume() == [second.uuid: both[1]])
    #expect(rig.on)
}

struct LegacyProfile: Codable, Equatable {
    let target: Identity
    let here, away: UInt16
}

@Test(arguments: ["history.json", "profile.json", "recovery.json"])
func retirementRetry(failed: String) throws {
    let rig = Rig(multiple: true)
    let old = Identity(vendor: 10, model: 20, serial: target.serial, uuid: UUID())
    let original = MonitorProfile(target: old, here: 1, away: [2])
    let owned = Recovery(target: old, state: .disabled, purpose: .watch)
    let sibling = Recovery(target: second, state: .disabled, purpose: .watch)
    try rig.store.save([old.uuid: original, second.uuid: both[1]])
    try rig.store.save([old.uuid: owned, second.uuid: sibling])
    rig[second].on = false
    #expect(throws: Failure.self) { try rig.control.restore(old) }
    let answers = ["2", "2", "reviewed", "retire"]
    #expect(throws: Failure.self) { try scripted(rig.control, ["2", "2", "reviewed", "no"]).run() }
    var control = rig.control
    control.store.beforeWrite = { if $0 == failed { throw Failure("disk full") } }
    #expect(throws: Failure.self) { try scripted(control, answers).run() }
    #expect(try rig.store.recovery()[old.uuid] == owned)
    if failed != "recovery.json" { #expect(try MonitorProfile.load(rig.store)[old.uuid] == original) }
    try scripted(rig.control, answers).run()
    let history: [Setup.Retired]? = try rig.store.load("history.json")
    #expect(history == [Setup.Retired(profile: original, recovery: owned)])
    let path = rig.store.root.appending(path: "history.json").path
    let attributes = try FileManager.default.attributesOfItem(atPath: path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    #expect(try rig.store.recovery() == [second.uuid: sibling])
    #expect(try MonitorProfile.load(rig.store) == [second.uuid: both[1]])
    #expect(rig.writes.isEmpty)
}

@Test func retirementRequiresAbsence() throws {
    let rig = Rig()
    try rig.store.save(LegacyRecovery(target: target, state: .pending), Recovery.file)
    let answers = ["2", "reviewed", "retire"]
    #expect(throws: Failure.self) { try scripted(rig.control, answers).run() }
    var control = rig.control
    control.discovery.screens = { throw Failure("cannot verify") }
    #expect(throws: Failure.self) { try scripted(control, answers).run() }
    rig.connected = false
    try scripted(rig.control, answers).run()
    #expect(try rig.store.recovery().isEmpty)
    #expect(rig.writes.isEmpty)
}

@Test func profileFormats() throws {
    let rig = Rig()
    #expect(try MonitorProfile.load(rig.store).isEmpty)
    try rig.store.save(LegacyProfile(target: target, here: 1, away: 2), MonitorProfile.file)
    let path = rig.store.root.appending(path: MonitorProfile.file)
    let bytes = try Data(contentsOf: path)
    let profile = MonitorProfile(target: target, here: 1, away: [2])
    #expect(try MonitorProfile.load(rig.store) == [target.uuid: profile])
    #expect(try Data(contentsOf: path) == bytes)
    let sibling = MonitorProfile(target: second, here: 4, away: [5, 6], needsSetup: true)
    let entries = [target.uuid: profile, second.uuid: sibling]
    try rig.store.save(entries)
    #expect(try MonitorProfile.load(rig.store) == entries)
    for away: [UInt16] in [[], [2, 2], [1]] {
        try rig.store.save([MonitorProfile(target: target, here: 1, away: away)], MonitorProfile.file)
        let damaged = try Data(contentsOf: path)
        #expect(throws: Failure.self) { try MonitorProfile.load(rig.store) }
        #expect(throws: Failure.self) { try rig.store.save(entries) }
        #expect(try Data(contentsOf: path) == damaged)
    }
}
