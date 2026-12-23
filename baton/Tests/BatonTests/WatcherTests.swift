import Foundation
import Testing
@testable import BatonCore

@Test func interruptedReads() {
    let rig = Rig()
    var watcher = Watcher(profile: MonitorProfile(target: target, here: 1, away: 2), apply: true, control: rig.control)
    watcher.poll()
    watcher.poll()
    #expect(watcher.lastIssue == "read failed")
    rig.inputs = ["2"]
    watcher.poll()
    #expect(watcher.lastIssue == nil)
    #expect(rig.writes.isEmpty)
}

@Test(arguments: [[6939, 6927], [3855, 3867], [17, 18]])
func switches(pair: [UInt16]) {
    let rig = Rig()
    let profile = MonitorProfile(target: target, here: pair[0], away: pair[1])
    let away = String(profile.away), here = String(profile.here)
    rig.inputs = [away, away, away, here, here, here]
    var watcher = Watcher(profile: profile, apply: true, control: rig.control)
    for _ in 0..<6 { watcher.poll() }
    #expect(rig.writes == ["disable", "enable"])
    var messages: [String] = []
    rig.inputs = [away, away]
    var preview = Watcher(profile: profile, apply: false, control: rig.control, report: { messages.append($0) })
    preview.poll(); preview.poll()
    #expect(messages.last?.contains("would-disable") == true)
    #expect(rig.writes.count == 2)
}

@Test func freshSamples() {
    let rig = Rig()
    var time = ContinuousClock.now
    let events = Events()
    var watcher = Watcher(profile: MonitorProfile(target: target, here: 1, away: 2), apply: true,
                          control: rig.control, events: events, now: { time })
    rig.inputs = ["2", "bad", "2", "3"] + Array(repeating: "2", count: 10)
    for _ in 0..<5 { watcher.poll() }
    time += .seconds(6)
    watcher.poll()
    rig.readHook = { events.change(sleeping: true) }
    watcher.poll(); watcher.poll()
    rig.readHook = {}
    events.change(sleeping: false)
    watcher.poll()
    rig.connected = false
    watcher.poll()
    rig.connected = true
    watcher.poll()
    time += .seconds(30)
    watcher.poll()
    #expect(rig.writes.isEmpty)
    watcher.poll()
    #expect(rig.writes == ["disable"])
}
