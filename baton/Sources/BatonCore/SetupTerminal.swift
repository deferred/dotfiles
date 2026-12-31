import Foundation

struct SetupTerminal {
    var input = FileHandle.standardInput
    var write: (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }
    var interactive = isatty(STDIN_FILENO) == 1 && isatty(STDERR_FILENO) == 1
        && ProcessInfo.processInfo.environment["TERM"] != "dumb"
    var color = ProcessInfo.processInfo.environment["NO_COLOR", default: ""].isEmpty
    var running: () -> Bool = { true }

    private func style(_ message: String, _ code: Int) -> String {
        interactive && color ? "\u{1b}[\(code)m\(message)\u{1b}[0m" : message
    }

    func line(_ message: String) { write(message + "\n") }
    func heading(_ message: String) { line("\n" + style(message, 1)) }
    func success(_ message: String) { line(style("✓", 32) + " " + message) }
    func warning(_ message: String) { line(style(message, 33)) }

    func progress(_ message: String) {
        if interactive { write("\r\u{1b}[2K" + style(message, 2)) }
        else { line(message) }
    }

    func clearProgress() {
        if interactive { write("\r\u{1b}[2K") }
    }

    private func key() throws -> UInt8 {
        var source = pollfd(fd: input.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while running() {
            let ready = poll(&source, 1, 200)
            if ready == 0 { continue }
            var byte: UInt8 = 0
            guard ready > 0, read(source.fd, &byte, 1) == 1, byte != 3, byte != 4 else { break }
            return byte
        }
        throw Failure("Setup cancelled.")
    }

    func ask(_ message: String) throws -> String {
        write(style(message, 1) + " ")
        var bytes: [UInt8] = []
        do {
            while true {
                let byte = try key()
                if byte == 10 { return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces) }
                bytes.append(byte)
            }
        } catch {
            line("")
            throw error
        }
    }

    func confirm(_ question: String, defaultYes: Bool = false) throws -> Bool {
        let prompt = question + (defaultYes ? " [Y/n]" : " [y/N]")
        while true {
            switch try ask(prompt).lowercased() {
            case "": return defaultYes
            case "y", "yes": return true
            case "n", "no": return false
            default: warning("Enter y or n.")
            }
        }
    }

    private func fits(_ rows: [String]) -> Bool {
        var size = winsize()
        guard ioctl(input.fileDescriptor, TIOCGWINSZ, &size) == 0 else { return false }
        if size.ws_row > 0 && rows.count >= Int(size.ws_row) { return false }
        return size.ws_col == 0 || rows.allSatisfy { $0.count + 2 < Int(size.ws_col) }
    }

    func menu(_ options: [String]) throws -> Int {
        let fd = input.fileDescriptor
        let hint = "↑↓ Select   Return Confirm   Ctrl+C Cancel"
        var saved = termios()
        guard interactive, fits(options + [hint]), tcgetattr(fd, &saved) == 0 else {
            for (index, option) in options.enumerated() { line("\(index + 1). \(option)") }
            while true {
                let answer = try ask("Choose a number [1]:")
                if answer.isEmpty { return 0 }
                if let number = Int(answer), (1...options.count).contains(number) { return number - 1 }
                warning("Enter a number from 1 to \(options.count).")
            }
        }

        var mode = saved
        mode.c_lflag &= ~tcflag_t(ICANON | ECHO)
        withUnsafeMutableBytes(of: &mode.c_cc) {
            $0[Int(VMIN)] = 1
            $0[Int(VTIME)] = 0
        }
        guard tcsetattr(fd, TCSANOW, &mode) == 0 else { throw Failure("Cannot read the arrow keys.") }
        defer { tcsetattr(fd, TCSAFLUSH, &saved) }

        var selected = 0
        let clear = "\r\u{1b}[\(options.count)A\u{1b}[J"
        while true {
            for (index, option) in options.enumerated() {
                line(index == selected ? style("❯ " + option, 36) : "  " + option)
            }
            write(style(hint, 2))
            defer { write(clear) }
            switch try key() {
            case 10, 13: return selected
            case 27:
                let prefix = try key()
                guard prefix == 91 || prefix == 79 else { continue }
                switch try key() {
                case 65: selected = (selected + options.count - 1) % options.count
                case 66: selected = (selected + 1) % options.count
                default: break
                }
            default: break
            }
        }
    }
}
