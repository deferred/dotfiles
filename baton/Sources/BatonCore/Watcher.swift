import AppKit
import CoreGraphics
import Foundation
import OSLog
import Synchronization

private let displayEvents = Events()
private let logger = Logger(subsystem: "local.baton", category: "watcher")
private let reconfigured: CGDisplayReconfigurationCallBack = { _, _, _ in displayEvents.change() }

package enum WatchMode { case automatic, preview }

package final class Watcher {
    typealias Instant = ContinuousClock.Instant
    struct Reading {
        let value: UInt16?
        let desktop: Desktop
        var online: Bool { desktop.online }
        let recovery: Recovery?
        var previewCleared: Recovery?
    }
    struct ReadFailure: Error {
        let desktop: Desktop?
        let underlying: any Error
    }
    struct Decision {
        let start: Instant
        let generation, sequence: Int
        let reading: Reading
    }
    final class Revision: Sendable {
        let sequence = Mutex(0)
    }

    final class Track {
        let profile: MonitorProfile
        init(_ profile: MonitorProfile) { self.profile = profile }
        var previous: UInt16?
        var name = "Saved monitor"
        var last, next: Instant?
        var lastIssue: String?
        var inputFailures = 0
        var backingOff = false
        var reading = false
        var ready: Decision?
        var previewCleared: Recovery?
        let revision = Revision()

        func resetReadFailures() {
            inputFailures = 0
            if backingOff { lastIssue = nil; backingOff = false }
        }
    }
    enum Action: String {
        case disable, enable
        case clearRecovery = "clear-recovery"
    }

    enum Completion: Sendable {
        case read(UUID, Instant, Int, Result<Reading, Error>)
        case write(UUID, Decision, Result<Action, Error>)
    }

    let tracks: [UUID: Track]
    let mode: WatchMode
    let control: DisplayControl
    let events: Events
    let now: () -> Instant
    let login: () throws -> Login
    private var table = WatchTable()
    var report: (String) -> Void = { print($0) }
    var progress: ((String) -> Void)?
    var logError: (String) -> Void = { text in logger.error("\(text, privacy: .public)") }
    typealias Job = @Sendable (DisplayControl, @escaping () -> Instant) -> Completion
    var submitRead: ((UUID, @escaping Job) -> Void)?
    var submitWrite: ((@escaping Job) -> Void)?
    private var jobs: [(isRead: Bool, run: Job)] = []

    func enqueue(read id: UUID? = nil, _ job: @escaping Job) {
        if let id, let submitRead { submitRead(id, job) }
        else if id == nil, let submitWrite { submitWrite(job) }
        else { jobs.append((id != nil, job)) }
    }

    private final class Inbox: Sendable {
        let pending = Mutex<[Completion]>([])
    }
    private let inbox = Inbox()
    private var generation = -1
    private var writing: UUID?

    init(profiles: [UUID: MonitorProfile], mode: WatchMode, control: DisplayControl, events: Events = Events(),
         now: @escaping () -> Instant = { .now }, login: @escaping () throws -> Login = Login.current) {
        tracks = profiles.mapValues(Track.init)
        self.mode = mode
        self.control = control
        self.events = events
        self.now = now
        self.login = login
    }

    private func show(_ track: Track, desktop: Desktop?, value: UInt16? = nil, status: String? = nil) {
        if let desktop { track.name = desktop.name }
        let input = MonitorInput(value, profile: track.profile)
        table.show(track.profile.target, name: track.name, input: input, desktop: desktop, status: status, report: report)
    }

    private func issue(_ track: Track, _ text: String, desktop: Desktop? = nil) {
        if mode == .preview { show(track, desktop: desktop, status: text) }
        else if text != track.lastIssue { logError("\(text) [\(track.profile.target.logID)]") }
        track.lastIssue = text
    }

    func finish(_ result: Completion) {
        inbox.pending.withLock { $0.append(result) }
    }

    private static func read(_ target: Identity, previewCleared: Recovery?, mode: WatchMode,
                             control: DisplayControl) throws -> Reading {
        var desktop: Desktop?
        do {
            let saved = try control.store.recovery()[target.uuid]
            let record = saved == previewCleared ? nil : saved
            var checkOnline = true
            if mode == .automatic, let record, record.target == target, record.state == .disabled {
                if try control.verifiedReturn(record) {
                    return Reading(value: nil, desktop: Desktop(name: "Saved monitor", online: true), recovery: record)
                }
                checkOnline = false
            }
            let current = try control.desktop(target, checkOnline: checkOnline)
            desktop = current
            if !current.online {
                guard record?.target == target, record?.purpose == .watch, record?.state == .disabled else {
                    if record != nil { throw Failure("Recovery pending. Check aspace list.") }
                    throw Failure("Cannot verify that Baton disconnected this desktop. Check aspace list.")
                }
            }
            return Reading(value: try control.discovery.input(target), desktop: current, recovery: record,
                           previewCleared: saved == previewCleared ? saved : nil)
        } catch {
            throw ReadFailure(desktop: desktop, underlying: error)
        }
    }

    private func failedRead(_ error: Error, on track: Track) {
        track.previous = nil
        let failure = error as? ReadFailure
        let cause = failure?.underlying ?? error
        track.inputFailures = cause is Discovery.InputUnavailable ? track.inputFailures + 1 : 0
        if (1...2).contains(track.inputFailures) {
            track.backingOff = false
            track.lastIssue = nil
            if mode == .preview { show(track, desktop: failure?.desktop, status: "Retrying input") }
            return
        }
        let delay = 30
        track.backingOff = true
        track.next = now() + .seconds(delay)
        let reason = mode == .automatic ? String(describing: cause)
                                        : MonitorInput.readError(cause) + " · Retrying in \(delay)s"
        issue(track, reason, desktop: failure?.desktop)
    }

    private func label(_ track: Track, _ reading: Reading) -> String {
        let desktop = reading.online ? "online" : "offline"
        return "\(track.profile.target.serial) setup=active desktop=\(desktop) "
            + "recovery=\(reading.recovery?.description ?? "none") input=\(reading.value.map(String.init) ?? "unused") decision="
    }

    private func accept(_ reading: Reading, on track: Track, start: Instant) {
        let profile = track.profile
        track.previewCleared = reading.previewCleared
        let sequence = track.revision.sequence.withLock { $0 }
        if reading.online && reading.recovery != nil {
            track.previous = nil
            track.ready = Decision(start: start, generation: generation, sequence: sequence, reading: reading)
            return
        }
        guard let value = reading.value else { return }
        let known = value == profile.here || profile.away.contains(value)
        let changed = track.previous != nil && track.previous != value
        let confirmed = known && track.previous == value && start - (track.last ?? start) <= .seconds(5)
        track.previous = known ? value : nil
        track.last = start
        if confirmed && reading.online == profile.away.contains(value) {
            track.ready = Decision(start: start, generation: generation, sequence: sequence, reading: reading)
        } else {
            if mode == .preview {
                let status = known && !confirmed ? (changed ? "Checking input change" : "Checking input") : nil
                show(track, desktop: reading.desktop, value: value, status: status)
            }
            if confirmed { track.lastIssue = nil }
        }
    }

    private static func execute(_ decision: Decision, target: Identity, revision: Revision, mode: WatchMode,
                                events: Events, control: DisplayControl, now: @escaping () -> Instant) throws -> Action {
        let reading = decision.reading
        let current = {
            events.snapshot.generation == decision.generation && revision.sequence.withLock { $0 } == decision.sequence
                && now() - decision.start <= .seconds(5)
                && (mode == .preview || (try? WriterLock.busy(control.store, name: "restore.lock")) == false)
        }
        if reading.online, let record = reading.recovery {
            guard record.target == target, try control.store.recovery()[target.uuid] == record,
                  try (mode == .automatic ? control.clearIfOnline(target) : control.online(target)) else {
                throw Failure("Unverified recovery")
            }
            return .clearRecovery
        }
        guard current() else { throw DisplayError.staleReading }
        if reading.online {
            if mode == .automatic { try control.disable(target, current: current) }
            else { try control.checkDisable(target, previewCleared: reading.previewCleared, current: current) }
            return .disable
        }
        guard let record = try control.store.recovery()[target.uuid], record == reading.recovery,
              try control.offline(target), current() else { throw Failure("Unverified disconnect") }
        if mode == .automatic { try control.restore(target, current: current) }
        return .enable
    }

    private func drain() {
        let results = inbox.pending.withLock { batch in
            defer { batch.removeAll() }
            return batch
        }
        for result in results {
            switch result {
            case let .read(id, start, epoch, sample):
                guard let track = tracks[id] else { continue }
                track.reading = false
                track.ready = nil
                guard epoch == generation, events.snapshot.generation == epoch else {
                    track.previous = nil
                    continue
                }
                do {
                    let reading = try sample.get()
                    guard reading.value == nil || now() - start <= .seconds(5) else {
                        throw ReadFailure(desktop: reading.desktop, underlying: DisplayError.staleReading)
                    }
                    track.resetReadFailures()
                    accept(reading, on: track, start: start)
                } catch { failedRead(error, on: track) }
            case let .write(id, decision, outcome):
                writing = nil
                guard let track = tracks[id], track.revision.sequence.withLock({ $0 }) == decision.sequence else { continue }
                let reading = decision.reading
                if mode == .automatic { track.previous = nil }
                do {
                    let action = try outcome.get()
                    track.lastIssue = nil
                    if mode == .automatic {
                        let label = label(track, reading)
                        logger.notice("\(label, privacy: .public)\(action.rawValue, privacy: .public)")
                    } else {
                        if action == .clearRecovery, decision.generation == generation {
                            track.previewCleared = decision.reading.recovery
                        }
                        let status = action == .clearRecovery ? "Desktop connection verified" : nil
                        show(track, desktop: reading.desktop, value: reading.value, status: status)
                    }
                } catch {
                    if mode == .preview { show(track, desktop: reading.desktop, value: reading.value, status: "Blocked: \(error)") }
                    else if events.snapshot.stopped || (generation == decision.generation && now() - decision.start <= .seconds(5)) {
                        issue(track, String(describing: error))
                        track.next = now() + .seconds(30)
                    }
                }
            }
        }
    }

    func poll() {
        let state = events.snapshot
        if mode == .preview, !state.stopped, !state.sleeping {
            table.refresh(control.store, login: login, now: now(), report: report)
        }
        defer {
            if let progress, !state.stopped, !state.sleeping {
                let retry = tracks.values.lazy.filter { $0.backingOff && !$0.reading }.compactMap(\.next).min()
                table.showProgress(now: now(), retryAt: retry, report: progress)
            }
        }
        if generation != state.generation {
            generation = state.generation
            for track in tracks.values {
                track.resetReadFailures()
                track.previous = nil
                track.ready = nil
                track.next = nil
                track.previewCleared = nil
            }
        }
        drain()
        guard !state.stopped, !state.sleeping else { return }
        for (id, track) in tracks where !track.reading && writing != id {
            if let reading = track.ready?.reading, reading.online && reading.recovery != nil { continue }
            let start = now()
            guard start >= (track.next ?? start) else { continue }
            track.reading = true
            track.next = start + .seconds(2)
            let target = track.profile.target
            let cleared = track.previewCleared
            enqueue(read: id) { [mode, revision = track.revision] control, _ in
                let result = Result { try Self.read(target, previewCleared: cleared, mode: mode, control: control) }
                // invalidate queued writes before the scheduler receives this sample
                revision.sequence.withLock { $0 += 1 }
                return .read(id, start, state.generation, result)
            }
        }
        drain()
        while writing == nil {
            let ready = tracks.values.filter { $0.ready != nil }
            guard let track = ready.first(where: { $0.ready?.reading.online == false }) ?? ready.first,
                  let decision = track.ready else { return }
            let id = track.profile.target.uuid
            // reserve the writer only if no newer result needs priority
            let reserved = inbox.pending.withLock { pending in
                guard pending.isEmpty else { return false }
                writing = id
                return true
            }
            guard reserved else {
                drain()
                continue
            }
            track.ready = nil
            enqueue { [mode, events, revision = track.revision, target = track.profile.target] control, now in
                .write(id, decision, Result {
                    try Self.execute(decision, target: target, revision: revision, mode: mode,
                                     events: events, control: control, now: now)
                })
            }
            drain()
        }
    }

    static func monitoringLock(_ store: Store) throws -> WriterLock {
        try WriterLock(store, name: "watcher.lock", wait: true)
    }

    static func startup(_ control: DisplayControl, login: () throws -> Login = Login.current) throws
        -> [UUID: MonitorProfile] {
        let store = control.store
        if try WriterLock.busy(store, name: "restore.lock") { return [:] }
        let stopped: Bool
        do { stopped = try store.stopped(login: login) }
        catch {
            logger.error("Automatic switching paused: \(String(describing: error), privacy: .public)")
            stopped = true
        }
        if stopped {
            recover(control)
            return [:]
        }
        return try control.resume { logger.error("\($0, privacy: .public)") }
    }

    private static func recover(_ control: DisplayControl) {
        do { try control.restore() }
        catch { logger.error("Recovery pending: \(String(describing: error), privacy: .public)") }
    }

    static func runRead(_ operation: @escaping @Sendable () -> Completion) async -> Completion? {
        // stopping can discard a read, but recovery must wait for writes
        let (results, sink) = AsyncStream<Completion>.makeStream()
        DispatchQueue.global().async {
            sink.yield(operation())
            sink.finish()
        }
        var iterator = results.makeAsyncIterator()
        return await iterator.next()
    }

    actor Session {
        private let watcher: Watcher

        init(watcher: sending Watcher) { self.watcher = watcher }

        init(profiles: [UUID: MonitorProfile], mode: WatchMode, events: Events,
             writer: DisplayControl.WriterState, root: URL, interactive: Bool) {
            let terminal = SetupTerminal(write: { FileHandle.standardOutput.write(Data($0.utf8)) },
                                         interactive: interactive)
            let control = DisplayControl(writer: writer, store: Store(root: root))
            let watcher = Watcher(profiles: profiles, mode: mode, control: control, events: events)
            watcher.report = { line in
                terminal.clearProgress()
                terminal.line(line)
            }
            if interactive { watcher.progress = terminal.progress }
            self.watcher = watcher
        }

        func run() async {
            let (updates, sink) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let inbox = watcher.inbox
            let writer = watcher.control.writer
            let root = watcher.control.store.root
            await withDiscardingTaskGroup { group in
                group.addTask {
                    while !Task.isCancelled {
                        sink.yield(())
                        do { try await Task.sleep(for: .milliseconds(100)) }
                        catch { return }
                    }
                }
                for await _ in updates {
                    if watcher.mode == .automatic,
                       (try? WriterLock.busy(watcher.control.store, name: "restore.lock")) != false {
                        watcher.events.change(stop: true)
                    }
                    watcher.poll()
                    if watcher.events.snapshot.stopped { break }
                    for job in watcher.jobs {
                        group.addTask {
                            let operation: @Sendable () -> Completion = {
                                let control = DisplayControl(writer: writer, store: Store(root: root))
                                return job.run(control, { .now })
                            }
                            let result: Completion
                            if job.isRead {
                                guard let sample = await Watcher.runRead(operation) else { return }
                                result = sample
                            } else {
                                result = await withCheckedContinuation { continuation in
                                    DispatchQueue.global().async { continuation.resume(returning: operation()) }
                                }
                            }
                            inbox.pending.withLock { $0.append(result) }
                            sink.yield(())
                        }
                    }
                    watcher.jobs.removeAll()
                }
                sink.finish()
                group.cancelAll()
            }
            watcher.drain()
        }
    }

    package static func start(mode: WatchMode) throws {
        let signals = displayEvents.signals()
        defer { signals.forEach { $0.cancel() } }
        try start(DisplayControl(), events: displayEvents, mode: mode)
    }

    static func start(_ control: DisplayControl, events: Events, mode: WatchMode,
                      login: @escaping () throws -> Login = Login.current) throws {
        let lock = try mode == .automatic ? WriterLock(control.store) : nil
        defer { withExtendedLifetime(lock) {} }
        defer { if mode == .automatic && events.snapshot.stopped { recover(control) } }
        let terminal = SetupTerminal(write: { FileHandle.standardOutput.write(Data($0.utf8)) },
                                     interactive: mode == .preview && isatty(STDOUT_FILENO) == 1
                                         && ProcessInfo.processInfo.environment["TERM"] != "dumb")
        let profiles = try mode == .automatic ? startup(control, login: login)
                                 : Controller.status(control, preview: true, login: login, report: terminal.line)
        guard !profiles.isEmpty, !events.snapshot.stopped else { return }
        let active = try mode == .automatic ? monitoringLock(control.store) : nil
        defer { withExtendedLifetime(active) {} }
        let id = profiles.values.map(\.target.logID).joined(separator: ", ")
        if mode == .automatic { logger.notice("Monitoring started [\(id, privacy: .public)]") }
        let center = NSWorkspace.shared.notificationCenter
        let sleep = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { _ in
            events.change(sleeping: true)
            if mode == .automatic { logger.notice("Sleep: pausing monitoring [\(id, privacy: .public)]") }
        }
        let wake = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
            events.change(sleeping: false)
            if mode == .automatic { logger.notice("Wake: checking monitor [\(id, privacy: .public)]") }
        }
        defer { center.removeObserver(sleep); center.removeObserver(wake) }
        guard CGDisplayRegisterReconfigurationCallback(reconfigured, nil) == .success else {
            throw Failure("Cannot observe display changes")
        }
        defer { CGDisplayRemoveReconfigurationCallback(reconfigured, nil) }
        let session = Session(profiles: profiles, mode: mode, events: events, writer: control.writer,
                              root: control.store.root, interactive: terminal.interactive)
        // keep the main run loop available for AppKit and CoreGraphics callbacks
        final class CompletionFlag: Sendable { let done = Mutex(false) }
        let flag = CompletionFlag()
        Task {
            await session.run()
            RunLoop.main.perform {
                flag.done.withLock { $0 = true }
                CFRunLoopStop(CFRunLoopGetMain())
            }
        }
        while !flag.done.withLock({ $0 }) { CFRunLoopRun() }
        terminal.clearProgress()
        if mode == .automatic { logger.notice("Monitoring stopped [\(id, privacy: .public)]") }
    }
}
