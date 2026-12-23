import AppKit
import CoreGraphics
import Foundation
import OSLog

private let displayEvents = Events()
private let logger = Logger(subsystem: "local.baton", category: "watcher")
private let reconfigured: CGDisplayReconfigurationCallBack = { _, _, _ in displayEvents.change() }

package struct Watcher {
    let profile: MonitorProfile
    let apply: Bool
    var control = DisplayControl()
    var events = Events()
    var now: () -> ContinuousClock.Instant = { .now }
    var report: (String) -> Void = { print($0) }
    var previous: UInt16?
    var last: ContinuousClock.Instant?
    var generation = -1
    var retry: ContinuousClock.Instant?
    var absent = false
    var lastIssue: String?
    var readInterrupted = false

    mutating func issue(_ text: String) {
        if !apply { report(text) }
        else if text != lastIssue {
            let id = profile.target.logID
            logger.error("\(text, privacy: .public) [\(id, privacy: .public)]")
        }
        lastIssue = text
    }

    mutating func poll() {
        let state = events.snapshot
        let start = now()
        if generation != state.generation {
            previous = nil
            generation = state.generation
            if absent { retry = nil }
        }
        guard !state.stopped, !state.sleeping, start >= (retry ?? start) else { return }
        if let last, start - last > .seconds(5) { previous = nil }
        let events = events, clock = now
        let current = { events.snapshot.generation == state.generation && clock() - start <= .seconds(5) }
        var acting = false
        do {
            let target = profile.target
            let recovery = try control.store.recovery()
            let online = try control.online(target)
            if !online {
                guard recovery?.target == target, recovery?.state == .disabled, try control.offline(target) else {
                    absent = true
                    retry = now() + .seconds(30)
                    previous = nil
                    readInterrupted = true
                    issue("Monitor missing or unverified. Check the cable or run baton setup.")
                    return
                }
            } else if apply, recovery?.target == target, current() {
                try control.clearIfOnline(target)
            }
            absent = false
            guard current() else { previous = nil; return }
            let input = try control.discovery.input(target)
            guard current() else { previous = nil; return }
            if readInterrupted {
                if apply { logger.notice("Input reads resumed [\(target.logID, privacy: .public)]") }
                readInterrupted = false
                lastIssue = nil
            }
            let time = now()
            if let last, time - last > .seconds(5) { previous = nil }
            last = time
            let known = input == profile.here || input == profile.away
            let confirmed = known && previous == input
            previous = known ? input : nil
            let change = confirmed && (online == (input == profile.away))
            let action = online ? "disable" : "enable"
            if !apply {
                if change && online {
                    do { try control.checkDisable(target, current: current) }
                    catch {
                        previous = nil
                        report("input=\(input) decision=hold reason=\(error)")
                        return
                    }
                }
                report("input=\(input) decision=\(change ? "would-" + action : "hold")")
            } else if change {
                acting = true
                previous = nil
                if online { try control.disable(target, current: current) }
                else { try control.restore(current: current) }
                logger.notice("Verified desktop change: \(action, privacy: .public) [\(target.logID, privacy: .public)]")
            }
            if acting { lastIssue = nil }
        } catch {
            previous = nil
            if acting { retry = now() + .seconds(30) }
            else { readInterrupted = true }
            issue("\(error)")
        }
    }

    package static func start(apply: Bool) throws {
        let control = DisplayControl()
        let lock = try apply ? WriterLock(control.store) : nil
        defer { withExtendedLifetime(lock) {} }
        if apply, try WriterLock.busy(control.store, name: "restore.lock") { return }
        let profile = try apply ? control.resume() : MonitorProfile.load(control.store)
        guard let profile else {
            if apply { logger.notice("Run baton setup") } else { print("Run baton setup") }
            return
        }
        let id = profile.target.logID
        if apply { logger.notice("Monitoring started [\(id, privacy: .public)]") }
        let events = displayEvents
        let center = NSWorkspace.shared.notificationCenter
        let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { _ in
            events.change(sleeping: true)
            if apply { logger.notice("Sleep: pausing monitoring [\(id, privacy: .public)]") }
        }
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
            events.change(sleeping: false)
            if apply { logger.notice("Wake: checking monitor [\(id, privacy: .public)]") }
        }
        defer { center.removeObserver(sleep); center.removeObserver(wake) }
        guard CGDisplayRegisterReconfigurationCallback(reconfigured, nil) == .success else {
            throw Failure("Cannot observe display changes")
        }
        defer { CGDisplayRemoveReconfigurationCallback(reconfigured, nil) }
        let signals = events.signals()
        defer { signals.forEach { $0.cancel() } }
        let worker = DispatchWorkItem {
            var watcher = Watcher(profile: profile, apply: apply, control: control, events: events)
            while !events.snapshot.stopped {
                if apply, (try? WriterLock.busy(control.store, name: "restore.lock")) != false { break }
                let next = ContinuousClock.now + .seconds(2)
                watcher.poll()
                while ContinuousClock.now < next && !events.snapshot.stopped { Thread.sleep(forTimeInterval: 0.1) }
            }
        }
        DispatchQueue.global().async(execute: worker)
        while worker.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        if apply {
            // exit cleanly so launchd respects a stop even if the cable is missing
            do { try control.restore() } catch {
                logger.error("Recovery pending: \(String(describing: error), privacy: .public) [\(id, privacy: .public)]")
            }
            logger.notice("Monitoring stopped [\(id, privacy: .public)]")
        }
    }
}
