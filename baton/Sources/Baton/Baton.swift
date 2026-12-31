import ArgumentParser
import BatonCore
import Foundation
import OSLog

@main
struct Baton: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Disconnect and reconnect displays when the monitor switches between computers.",
        discussion: """
        With baton, macOS uses a shared monitor only when it shows this Mac’s desktop.
        That keeps windows and the cursor from disappearing onto a hidden screen.

        EXAMPLES:
          baton setup           Configure shared displays.
          baton start           Start automatic switching.
          baton status          Check the current state.
          baton status --watch  Watch switching and display changes.
          baton stop            Stop automatic switching.
        """,
        subcommands: [SetupCommand.self, Start.self, Stop.self, Status.self])
}

struct SetupCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup",
        abstract: "Set up a shared monitor or remove its saved inputs.",
        discussion: """
        Run baton stop on each Mac. Set up one Mac at a time. Keep the lid open and the built-in screen on.

        Keep this terminal visible on another screen. Use the arrow keys and Return to choose a monitor. \
        Use the monitor's input menu to switch between computers.

        The test briefly disconnects the monitor from this Mac. When prompted, switch back to this Mac within 60 seconds.

        Repeat setup after changing cables or ports. You can remove a saved monitor even when unplugged.

        Run baton status to check whether automatic switching is on.
        """)

    func run() throws {
        try Setup.start()
        try Controller.afterSetup()
    }
}

struct Start: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Start automatic display switching.",
        discussion: """
        baton runs in the background. Keep the lid open and the built-in screen on. \
        Use the monitor controls to switch inputs.

        Run baton status to check switching or baton stop to pause it.
        """)

    @Flag(help: .hidden) var agent = false

    func run() throws {
        do {
            if agent { try Watcher.start(mode: .automatic) }
            else { try Controller.start() }
        }
        catch {
            Logger(subsystem: "local.baton", category: "startup")
                .error("Startup failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }
}

struct Stop: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Stop switching and re-enable displays baton disabled.",
        discussion: """
        baton keeps your setup. Switching resumes when you run baton start or log in again.

        If a display stays disconnected, check baton status. If the UUID changed, \
        reconnect to the original port and run baton stop again.

        For manual recovery, run aspace list. Use aspace enable UUID only after you verify the display. \
        If the old connection is gone for good, choose Retire old connection in baton setup, then add the new connection.
        """)

    func run() throws { try Controller.stop() }
}

struct Status: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show monitoring and display status.")

    @Flag(name: .shortAndLong, help: "Show changes to switching, displays and proposed actions. Press Ctrl+C to exit.")
    var watch = false

    func run() throws {
        if watch { try Watcher.start(mode: .preview) }
        else { try Controller.status() }
    }
}
