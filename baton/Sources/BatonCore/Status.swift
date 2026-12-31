import Foundation

enum Switching: Equatable {
    case running, paused, stopped, unknown(String)

    init(_ store: Store, login: () throws -> Login) {
        do {
            if try store.stopped(login: login) { self = .paused }
            else { self = try WriterLock.busy(store, name: "watcher.lock") ? .running : .stopped }
        } catch { self = .unknown(String(describing: error)) }
    }

    var label: String {
        switch self {
        case .running: "Running"
        case .paused: "Paused"
        case .stopped: "Stopped"
        case .unknown: "Unknown"
        }
    }

    var summary: String {
        let text = "Automatic switching: \(label)"
        switch self {
        case .running: return text
        case .paused: return text + ". Run baton start to resume."
        case .stopped: return text + ". Run baton start to enable it."
        case .unknown(let error): return text + ". \(error)"
        }
    }
}

enum MonitorInput {
    case here, away, unknown(UInt16), unavailable

    static func readError(_ error: Error) -> String {
        if error is Discovery.InputUnavailable { return "Cannot read monitor input: \(error)" }
        return String(describing: error)
    }

    init(_ value: UInt16?, profile: MonitorProfile?) {
        guard let value else { self = .unavailable; return }
        if value == profile?.here { self = .here }
        else if profile?.away.contains(value) == true { self = .away }
        else { self = .unknown(value) }
    }

    var showing: String {
        switch self {
        case .here: "This Mac"
        case .away: "Another computer"
        case .unknown: "Unknown"
        case .unavailable: "Unavailable"
        }
    }

    func status(online: Bool, switching: Switching) -> String {
        switch self {
        case .unknown(let value): return "Unknown input (\(value))"
        case .unavailable: return "Cannot read monitor input"
        case .here where online, .away where !online: return "In sync"
        default:
            let action = online ? "disconnect" : "reconnect"
            switch switching {
            case .running: return "Would \(action)"
            case .paused: return "Would \(action) when switching resumes"
            case .stopped: return "Would \(action) when switching starts"
            case .unknown: return "Cannot verify switching state"
            }
        }
    }
}

extension DisplayControl {
    func displayStatus(_ target: Identity, profile: MonitorProfile?, recovery: Recovery?, switching: Switching,
                       badProfiles: Bool, badRecovery: Bool) -> String {
        var desktop: Desktop?
        var input = MonitorInput.unavailable
        var issues: [String] = []
        do {
            desktop = try self.desktop(target)
            let value = try discovery.input(target)
            input = MonitorInput(value, profile: profile?.needsSetup == false ? profile : nil)
        } catch { issues.append(MonitorInput.readError(error)) }

        let managed = profile?.needsSetup == false && recovery?.state == .disabled && recovery?.purpose == .watch
        var connection = desktop?.status ?? "Unavailable"
        if badRecovery { issues.append("Cannot verify recovery records.") }
        else if recovery != nil {
            if managed, desktop?.online == false { connection = "Disconnected by Baton" }
            else { issues.append("Recovery pending. Run baton stop.") }
        } else if desktop?.online == false {
            issues.append("Cannot verify that Baton disconnected this desktop. Check aspace list.")
        }
        if badProfiles { issues.append("Cannot verify saved setup.") }
        else if profile?.needsSetup == true { issues.append("Setup needed. Run baton setup.") }
        else if profile == nil { issues.append("No saved setup for this connection.") }

        let name = desktop?.name ?? (profile == nil ? "Saved connection" : "Saved monitor")
        let status = issues.isEmpty ? input.status(online: desktop?.online == true, switching: switching)
                                    : issues.joined(separator: " ")
        return """

        \(target.title(name))
          Showing:      \(input.showing)
          Mac desktop:  \(connection)
          Status:       \(status)
        """
    }
}

struct WatchTable {
    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var date: () -> Date = Date.init
    private var nextCheck: ContinuousClock.Instant?
    private var switching = Switching.stopped
    private var lastRows: [UUID: [String]] = [:]
    private var lastChecked: String?
    private var lastProgress: String?
    private var monitorWidth = 30
    private var rows = 0

    mutating func showProgress(now: ContinuousClock.Instant, retryAt: ContinuousClock.Instant?, report: (String) -> Void) {
        guard let lastChecked else { return }
        var text = "Last checked: \(lastChecked)"
        if let retryAt, retryAt > now {
            let seconds = Int(ceil((retryAt - now) / .seconds(1)))
            text += " · Retrying in \(seconds)s"
        }
        guard text != lastProgress else { return }
        lastProgress = text
        report(text + " · Press Ctrl+C to exit")
    }

    mutating func refresh(_ store: Store, login: () throws -> Login, now: ContinuousClock.Instant,
                          report: (String) -> Void) {
        if let nextCheck, now < nextCheck { return }
        let current = Switching(store, login: login)
        if nextCheck == nil || switching != current {
            report("\(Self.time.string(from: date()))  \(current.summary)")
            lastProgress = nil
        }
        switching = current
        nextCheck = now + .seconds(1)
    }

    mutating func show(_ target: Identity, name: String, input: MonitorInput, desktop: Desktop?, status: String?,
                       report: (String) -> Void) {
        let time = Self.time.string(from: date())
        lastChecked = time

        let title = target.title(name)
        let fields = [switching.label, title, input.showing, desktop?.status ?? "Unavailable"]
        let message = status ?? input.status(online: desktop?.online == true, switching: switching)
        let row = fields + [message]
        guard lastRows.updateValue(row, forKey: target.uuid) != row else { return }
        lastProgress = nil

        if title.count > monitorWidth {
            monitorWidth = title.count
            rows = 0
        }
        let widths = [8, 9, monitorWidth, 16, 12]
        func line(_ fields: [String], _ status: String) -> String {
            zip(fields, widths).map { field, width in
                field + String(repeating: " ", count: max(0, width - field.count) + 2)
            }.joined() + status
        }
        if rows % 20 == 0 {
            report(line(["Time", "Switching", "Monitor", "Showing", "Mac desktop"], "Status"))
            report((widths + [21]).map { String(repeating: "-", count: $0) }.joined(separator: "  "))
        }
        report(line([time] + fields, message))
        rows += 1
    }
}
