import ArgumentParser
import BatonCore
import Foundation
import OSLog

@main
struct Baton: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Preview shared display changes.",
        discussion: """
        Stop both watchers before setup. Run baton setup on one Mac at a time.
        Use the monitor controls to select inputs. Repeat setup after changing cables or ports.
        Run baton restore to stop switching and restore the desktop. Resume with baton apply or at login.
        For manual recovery, check aspace list and run aspace enable UUID for the correct display.
        """,
        subcommands: [SetupCommand.self, Apply.self, Status.self, Restore.self])
    func run() throws { try Watcher.start(apply: false) }
}

struct SetupCommand: ParsableCommand {
    func run() throws {
        try Setup.start()
        let plist = URL.homeDirectory.appending(path: "Library/LaunchAgents/local.baton.plist")
        if FileManager.default.fileExists(atPath: plist.path) {
            try Controller.startAgent()
        } else {
            print("Setup complete. Run baton apply to start switching.")
        }
    }
    static let configuration = CommandConfiguration(commandName: "setup", abstract: "Learn two inputs.")
}
struct Apply: ParsableCommand {
    func run() throws {
        do { try Watcher.start(apply: true) }
        catch {
            Logger(subsystem: "local.baton", category: "startup")
                .error("Startup failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
    static let configuration = CommandConfiguration(abstract: "Follow the selected input.")
}
struct Status: ParsableCommand {
    func run() throws { try Controller.status() }
    static let configuration = CommandConfiguration(abstract: "Show controller and recovery state.")
}
struct Restore: ParsableCommand {
    func run() throws { try Controller.restore() }
    static let configuration = CommandConfiguration(abstract: "Stop switching and restore the desktop.")
}
