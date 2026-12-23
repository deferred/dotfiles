import Foundation
import Testing
@testable import BatonCore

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

@Test func selectsSecondMonitor() throws {
    let rig = Rig()
    rig.inputs = ["17", "17", "18", "18", "17", "17"]
    var answers = ["2", "", "", "yes"]
    var messages: [String] = []
    let setup = Setup(control: twoMonitors(rig), prompt: { _ in answers.removeFirst() },
                      wait: {}, report: { messages.append($0) })
    try setup.run()
    #expect(messages.prefix(2) == ["1: LG (B43)", "2: Acer (A42)"])
    #expect(rig.writes == ["disable", "enable"])
    #expect(try MonitorProfile.load(rig.store)?.target == target)
}

@Test(arguments: ["0", "3", "invalid", "cancel"])
func rejectsInvalidSelection(answer: String) throws {
    let rig = Rig()
    let old = MonitorProfile(target: target, here: 1, away: 2)
    try rig.store.save(old, "profile.json")
    let setup = Setup(control: twoMonitors(rig), prompt: { message in
        #expect(message.contains("monitor number"))
        if answer == "cancel" { throw Failure("Setup cancelled") }
        return answer
    }, report: { _ in })
    #expect(throws: Failure.self) { try setup.run() }
    #expect(rig.writes.isEmpty)
    #expect(try MonitorProfile.load(rig.store) == old)
}

@Test func reportsRejectedMonitorBeforeLearning() throws {
    let rig = Rig()
    rig.inputs = ["17", "17", "18", "18", "17", "17"]
    var messages: [String] = []
    var answers = ["", "", "yes"]
    let setup = Setup(control: twoMonitors(rig, serial: "0000"), prompt: { message in
        #expect(messages.first?.contains("Skipping LG: missing or invalid serial") == true)
        #expect(!message.contains("monitor number"))
        return answers.removeFirst()
    }, wait: {}, report: { messages.append($0) })
    try setup.run()
    #expect(try MonitorProfile.load(rig.store)?.target == target)
}

@Test(arguments: ["success", "unstable", "equal", "cancel", "timeout", "read", "restore", "decline"])
func learnsOnlyAfterRecovery(scenario: String) throws {
    let rig = Rig()
    let old = MonitorProfile(target: target, here: 1, away: 2)
    try rig.store.save(old, "profile.json")
    rig.inputs = ["17", "17", "18", "18", "18", "17", "17"]
    if scenario == "unstable" { rig.inputs[1] = "19" }
    if scenario == "equal" { rig.inputs[2...3] = ["17", "17"] }
    if scenario == "read" { rig.inputs[4] = "65536" }
    var answers = ["", "", scenario == "decline" ? "no" : "yes"]
    var time = ContinuousClock.now
    let events = Events()
    let setup = Setup(control: rig.control, events: events, prompt: { _ in answers.removeFirst() }, now: { time }, wait: {
        time += .seconds(scenario == "timeout" ? 61 : 1)
        if !rig.on && scenario == "cancel" { events.change(stop: true) }
        if !rig.on && scenario == "restore" { rig.connected = false }
    })
    if scenario == "success" {
        try setup.run()
        #expect(try MonitorProfile.load(rig.store) == MonitorProfile(target: target, here: 17, away: 18))
    } else {
        #expect(throws: Failure.self) { try setup.run() }
        #expect(try MonitorProfile.load(rig.store) == old)
    }
    if scenario == "restore" { #expect(try rig.store.recovery()?.state == .disabled) }
    else { #expect(rig.on) }
}
