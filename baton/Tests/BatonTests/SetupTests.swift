import Foundation
import Testing
@testable import BatonCore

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
