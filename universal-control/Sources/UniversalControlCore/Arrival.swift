import CoreGraphics
import Darwin
import Foundation

public enum CenterAction: String, CaseIterable, Sendable {
    case ping
    case send
    case west
    case east

    public var wireCode: UInt8 {
        switch self {
        case .ping: 0
        case .send: 1
        case .west: 3
        case .east: 4
        }
    }

    public var isMove: Bool { self == .west || self == .east }
}

public enum CenterResult: UInt8 {
    case completed = 1
    case edge = 2

    public func receipt(token: String) -> Data {
        Data((self == .edge ? "\(token):edge" : token).utf8)
    }
}

public enum ArrivalError: Error, LocalizedError, Equatable {
    case noCurrentDisplay
    case pointerCenterFailed
    case yabaiUnavailable
    case displayLookupFailed
    case windowLookupFailed
    case focusFailed
    case deadlineExpired

    public var errorDescription: String? {
        switch self {
        case .noCurrentDisplay: "could not identify the current display"
        case .pointerCenterFailed: "could not center the pointer"
        case .yabaiUnavailable: "yabai is required to focus windows"
        case .displayLookupFailed: "display lookup failed"
        case .windowLookupFailed: "window lookup failed"
        case .focusFailed: "window focus failed"
        case .deadlineExpired: "arrival deadline expired"
        }
    }
}

public struct Arrival {
    struct CommandResult {
        let status: Int32
        let output: String
        let error: String

        init(status: Int32, output: String = "", error: String = "") {
            self.status = status
            self.output = output
            self.error = error
        }
    }

    private struct Display: Decodable {
        let id: CGDirectDisplayID
        let index: Int
    }

    private struct Window: Decodable {
        let id: UInt64
        let display: Int?
        let role: String?
        let rootWindow: Bool?
        let hasAXReference: Bool?
        let isVisible: Bool?

        enum CodingKeys: String, CodingKey {
            case id
            case display
            case role
            case rootWindow = "root-window"
            case hasAXReference = "has-ax-reference"
            case isVisible = "is-visible"
        }
    }

    private struct Space: Decodable {
        let index: Int
        let isVisible: Bool

        enum CodingKeys: String, CodingKey {
            case index
            case isVisible = "is-visible"
        }
    }

    private let command: ([String], TimeInterval) throws -> CommandResult
    private let currentDisplay: () throws -> CGDirectDisplayID
    private let warp: (CGPoint) -> Bool
    private let now: () -> Date
    private let decoder = JSONDecoder()

    public init(yabai: String? = nil) {
        let executable = yabai ?? YabaiExecutable.resolve()
        command = { arguments, timeout in
            try Self.runProcess(executable: executable, arguments: arguments, timeout: timeout)
        }
        if ProcessInfo.processInfo.environment["UNIVERSAL_CONTROL_TEST"] == "1" {
            currentDisplay = { 42 }
            warp = { _ in true }
        } else {
            currentDisplay = {
                guard let event = CGEvent(source: nil) else { throw ArrivalError.noCurrentDisplay }
                let point = event.location
                var displays = [CGDirectDisplayID](repeating: 0, count: 32)
                var count: UInt32 = 0
                guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success,
                      let display = displays.prefix(Int(count)).first(where: { CGDisplayBounds($0).contains(point) })
                else { throw ArrivalError.noCurrentDisplay }
                return display
            }
            warp = { point in CGWarpMouseCursorPosition(point) == .success }
        }
        now = Date.init
    }

    init(
        command: @escaping ([String]) throws -> CommandResult,
        focusCommand: (([String], TimeInterval) throws -> CommandResult)? = nil,
        currentDisplay: @escaping () throws -> CGDirectDisplayID,
        warp: @escaping (CGPoint) -> Bool,
        now: @escaping () -> Date = Date.init
    ) {
        self.command = focusCommand ?? { arguments, _ in try command(arguments) }
        self.currentDisplay = currentDisplay
        self.warp = warp
        self.now = now
    }

    @discardableResult
    public func arrive(toward direction: PeerDirection? = nil, until deadline: Date? = nil) throws -> CenterResult {
        try check(deadline)
        let focusDeadline = min(now().addingTimeInterval(2), deadline ?? .distantFuture)
        let target: Display?
        if let direction {
            guard let neighbor = try neighbor(in: direction, until: focusDeadline) else { return .edge }
            target = neighbor
        } else {
            target = nil
        }
        let display = try target?.id ?? currentDisplay()
        let bounds = CGDisplayBounds(display)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        guard warp(center) else { throw ArrivalError.pointerCenterFailed }
        try check(deadline)
        do {
            let index = try target?.index ?? displayIndex(for: display, until: focusDeadline)
            try focus(displayIndex: index, until: focusDeadline)
        } catch {
            if now() < (deadline ?? .distantFuture) { _ = warp(center) }
            throw error
        }
        try check(deadline)
        guard warp(center) else { throw ArrivalError.pointerCenterFailed }
        return .completed
    }

    private func neighbor(in direction: PeerDirection, until deadline: Date) throws -> Display? {
        let lookup = try runCommand(
            ["-m", "query", "--displays", "id,index", "--display", direction.rawValue],
            until: deadline
        )
        if lookup.status != 0, lookup.error.trimmingCharacters(in: .whitespacesAndNewlines) ==
            "could not locate a \(direction.rawValue)ward display." { return nil }
        guard lookup.status == 0,
              let display = try? decoder.decode(Display.self, from: Data(lookup.output.utf8)),
              display.id > 0, display.index > 0 else { throw ArrivalError.displayLookupFailed }
        return display
    }

    private func displayIndex(for display: CGDirectDisplayID, until deadline: Date) throws -> Int {
        let displayResult = try runCommand(["-m", "query", "--displays", "id,index"], until: deadline)
        guard displayResult.status == 0,
              let displays = try? decoder.decode([Display].self, from: Data(displayResult.output.utf8)),
              let index = displays.first(where: { $0.id == display })?.index
        else { throw ArrivalError.displayLookupFailed }
        return index
    }

    private func focus(displayIndex index: Int, until deadline: Date) throws {
        let properties = "id,display,role,root-window,has-ax-reference,is-visible"
        let mouse = try runCommand(["-m", "query", "--windows", properties, "--window", "mouse"], until: deadline)
        if mouse.status == 0 {
            guard let window = try decodeWindow(mouse.output) else { throw ArrivalError.windowLookupFailed }
            if eligible(window, displayIndex: index) {
                try focus(window: window.id, until: deadline)
                return
            }
        } else if mouse.error.trimmingCharacters(in: .whitespacesAndNewlines) !=
                    "could not locate a window below the cursor." {
            throw ArrivalError.windowLookupFailed
        }

        let spaces = try runCommand(
            ["-m", "query", "--spaces", "index,is-visible", "--display", String(index)],
            until: deadline
        )
        guard spaces.status == 0,
              let decodedSpaces = try? decoder.decode([Space].self, from: Data(spaces.output.utf8))
        else { throw ArrivalError.windowLookupFailed }
        guard let visibleSpace = decodedSpaces.first(where: \.isVisible) else { return }

        let windows = try runCommand(
            ["-m", "query", "--windows", properties, "--space", String(visibleSpace.index)],
            until: deadline
        )
        guard windows.status == 0,
              let candidates = try? decoder.decode([Window].self, from: Data(windows.output.utf8))
        else { throw ArrivalError.windowLookupFailed }
        guard let window = candidates.first(where: { eligible($0, displayIndex: index) }) else { return }
        try focus(window: window.id, until: deadline)
    }

    private func decodeWindow(_ output: String) throws -> Window? {
        let data = Data(output.utf8)
        if let window = try? decoder.decode(Window.self, from: data) { return window }
        if let windows = try? decoder.decode([Window].self, from: data) { return windows.first }
        throw ArrivalError.windowLookupFailed
    }

    private func eligible(_ window: Window, displayIndex: Int) -> Bool {
        window.display == displayIndex &&
            window.role == "AXWindow" &&
            window.rootWindow == true &&
            window.hasAXReference == true &&
            window.isVisible == true
    }

    private func focus(window: UInt64, until deadline: Date) throws {
        let result = try runCommand(["-m", "window", "--focus", String(window)], until: deadline)
        guard result.status == 0 else { throw ArrivalError.focusFailed }
        try check(deadline)
    }

    private func runCommand(_ arguments: [String], until deadline: Date) throws -> CommandResult {
        let remaining = deadline.timeIntervalSince(now())
        guard remaining > 0 else { throw ArrivalError.deadlineExpired }
        let result = try command(arguments, remaining)
        try check(deadline)
        return result
    }

    private func check(_ deadline: Date?) throws {
        if let deadline, now() >= deadline { throw ArrivalError.deadlineExpired }
    }

    private static func drain(descriptor: Int32, into data: inout Data) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress, bytes.count)
            }
            if count > 0 {
                data.append(contentsOf: buffer.prefix(count))
            } else if count == 0 {
                return false
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return true
            } else {
                return false
            }
        }
    }

    static func runProcess(
        executable: String,
        arguments: [String],
        timeout: TimeInterval? = nil
    ) throws -> CommandResult {
        let process = Process()
        if executable.contains("/") {
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [executable] + arguments
        }
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        do {
            try process.run()
        } catch {
            throw ArrivalError.yabaiUnavailable
        }

        let outputDescriptor = output.fileHandleForReading.fileDescriptor
        let errorDescriptor = error.fileHandleForReading.fileDescriptor
        _ = fcntl(outputDescriptor, F_SETFL, fcntl(outputDescriptor, F_GETFL) | O_NONBLOCK)
        _ = fcntl(errorDescriptor, F_SETFL, fcntl(errorDescriptor, F_GETFL) | O_NONBLOCK)

        var outputData = Data()
        var errorData = Data()
        var outputOpen = true
        var errorOpen = true
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        var timedOut = false

        while true {
            if outputOpen { outputOpen = drain(descriptor: outputDescriptor, into: &outputData) }
            if errorOpen { errorOpen = drain(descriptor: errorDescriptor, into: &errorData) }
            if !process.isRunning && !outputOpen && !errorOpen { break }
            if let deadline, Date() >= deadline, process.isRunning {
                timedOut = true
                break
            }
            Thread.sleep(forTimeInterval: 0.005)
        }

        if timedOut {
            process.terminate()
            let cleanupDeadline = Date().addingTimeInterval(0.1)
            while process.isRunning && Date() < cleanupDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            for _ in 0..<20 where outputOpen || errorOpen {
                if outputOpen { outputOpen = drain(descriptor: outputDescriptor, into: &outputData) }
                if errorOpen { errorOpen = drain(descriptor: errorDescriptor, into: &errorData) }
                if outputOpen || errorOpen { Thread.sleep(forTimeInterval: 0.005) }
            }
            return CommandResult(status: -1)
        }

        process.waitUntilExit()
        let stdout = String(data: outputData, encoding: .utf8) ?? ""
        let stderr = String(data: errorData, encoding: .utf8) ?? ""
        return CommandResult(status: process.terminationStatus, output: stdout, error: stderr)
    }
}
