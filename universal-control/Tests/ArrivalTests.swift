import CoreGraphics
import Foundation
import Testing
@testable import UniversalControlCore

private func result(_ output: String, status: Int32 = 0, error: String = "") -> Arrival.CommandResult {
    Arrival.CommandResult(status: status, output: output, error: error)
}

private func makeArrival(
    _ handler: @escaping ([String]) -> Arrival.CommandResult
) -> (Arrival, () -> [String]) {
    var calls = [[String]]()
    let arrival = Arrival(
        command: { arguments in
            calls.append(arguments)
            return handler(arguments)
        },
        currentDisplay: { 42 },
        warp: { _ in true }
    )
    return (arrival, { calls.flatMap { $0 } })
}

@Test
func westMoveStopsWithoutWarpingAtTheLastDisplay() throws {
    let arrival = Arrival(
        command: { _ in result("", status: 1, error: "could not locate a westward display.\n") },
        currentDisplay: { 42 },
        warp: { _ in Issue.record("unexpected pointer movement"); return false }
    )

    let outcome = try arrival.arrive(toward: .west)
    #expect(outcome == .edge)
}

@Test
func prefersAnEligibleWindowUnderThePointer() throws {
    let (arrival, calls) = makeArrival { arguments in
        if arguments == ["-m", "query", "--displays", "id,index"] {
            return result("[{\"id\":42,\"index\":3}]")
        }
        if arguments.count == 6 && arguments[0] == "-m" && arguments[1] == "query" &&
            arguments[2] == "--windows" && arguments[4] == "--window" && arguments[5] == "mouse" {
            return result("{\"id\":501,\"display\":3,\"role\":\"AXWindow\",\"root-window\":true,\"has-ax-reference\":true,\"is-visible\":true}")
        }
        if arguments == ["-m", "window", "--focus", "501"] {
            return result("")
        }
        return result("", status: 1, error: "unexpected command")
    }

    try arrival.arrive()
    #expect(calls().contains("501"))
    #expect(!calls().contains("--space"))
}

@Test
func fallsBackToTheFirstVisibleRootWindow() throws {
    let (arrival, calls) = makeArrival { arguments in
        if arguments == ["-m", "query", "--displays", "id,index"] {
            return result("[{\"id\":42,\"index\":3}]")
        }
        if arguments.count == 6 && arguments[0] == "-m" && arguments[1] == "query" &&
            arguments[2] == "--windows" && arguments[4] == "--window" && arguments[5] == "mouse" {
            return result("", status: 1, error: "could not locate a window below the cursor.")
        }
        if arguments == ["-m", "query", "--spaces", "index,is-visible", "--display", "3"] {
            return result("[{\"index\":7,\"is-visible\":true}]")
        }
        if arguments.count == 6 && arguments[0] == "-m" && arguments[1] == "query" &&
            arguments[2] == "--windows" && arguments[4] == "--space" && arguments[5] == "7" {
            return result("[{\"id\":601,\"display\":3,\"role\":\"AXWindow\",\"root-window\":true,\"has-ax-reference\":true,\"is-visible\":true}]")
        }
        if arguments == ["-m", "window", "--focus", "601"] {
            return result("")
        }
        return result("", status: 1, error: "unexpected command")
    }

    try arrival.arrive()
    #expect(calls().contains("601"))
}

@Test
func reportsMouseLookupFailuresWithoutFallbackQueries() {
    let (arrival, calls) = makeArrival { arguments in
        if arguments == ["-m", "query", "--displays", "id,index"] {
            return result("[{\"id\":42,\"index\":3}]")
        }
        return result("", status: 1, error: "connection failed")
    }

    #expect(throws: ArrivalError.windowLookupFailed) {
        try arrival.arrive()
    }
    #expect(!calls().contains("--space"))
}

@Test
func rejectsTruncatedMouseWindowResponses() {
    let (arrival, calls) = makeArrival { arguments in
        if arguments == ["-m", "query", "--displays", "id,index"] {
            return result("[{\"id\":42,\"index\":3}]")
        }
        if arguments.count == 6 && arguments[0] == "-m" && arguments[1] == "query" &&
            arguments[2] == "--windows" && arguments[4] == "--window" && arguments[5] == "mouse" {
            return result("")
        }
        return result("", status: 1, error: "unexpected command")
    }

    #expect(throws: ArrivalError.windowLookupFailed) {
        try arrival.arrive()
    }
    #expect(!calls().contains("--space"))
}

@Test
func doesNotUseFallbackWhenThePreferredWindowCannotFocus() {
    let (arrival, calls) = makeArrival { arguments in
        if arguments == ["-m", "query", "--displays", "id,index"] {
            return result("[{\"id\":42,\"index\":3}]")
        }
        if arguments.count == 6 && arguments[0] == "-m" && arguments[1] == "query" &&
            arguments[2] == "--windows" && arguments[4] == "--window" && arguments[5] == "mouse" {
            return result("{\"id\":501,\"display\":3,\"role\":\"AXWindow\",\"root-window\":true,\"has-ax-reference\":true,\"is-visible\":true}")
        }
        if arguments == ["-m", "window", "--focus", "501"] {
            return result("", status: 1)
        }
        return result("", status: 1, error: "unexpected command")
    }

    #expect(throws: ArrivalError.focusFailed) {
        try arrival.arrive()
    }
    #expect(!calls().contains("--space"))
}

@Test
func emptyDisplaysStillCompleteArrival() throws {
    let (arrival, calls) = makeArrival { arguments in
        if arguments == ["-m", "query", "--displays", "id,index"] {
            return result("[{\"id\":42,\"index\":3}]")
        }
        if arguments.count == 6 && arguments[0] == "-m" && arguments[1] == "query" &&
            arguments[2] == "--windows" && arguments[4] == "--window" && arguments[5] == "mouse" {
            return result("", status: 1, error: "could not locate a window below the cursor.")
        }
        if arguments == ["-m", "query", "--spaces", "index,is-visible", "--display", "3"] {
            return result("[]")
        }
        return result("", status: 1, error: "unexpected command")
    }

    try arrival.arrive()
    #expect(!calls().contains("--space"))
}

@Test
func drainsLargeYabaiOutputWithoutDeadlocking() throws {
    let result = try Arrival.runProcess(
        executable: "/bin/sh",
        arguments: ["-c", "printf '%*s' 131072 ''; printf '%*s' 131072 '' >&2"],
        timeout: 2
    )

    #expect(result.status == 0)
    #expect(result.output.utf8.count == 131072)
    #expect(result.error.utf8.count == 131072)
}

@Test
func timesOutAYabaiQueryThatDoesNotTerminate() throws {
    let started = Date()
    let result = try Arrival.runProcess(
        executable: "/bin/sh",
        arguments: ["-c", "sleep 5"],
        timeout: 0.1
    )

    #expect(result.status == -1)
    #expect(Date().timeIntervalSince(started) < 1)
}

@Test
func focusSharesOneBudgetAndRecentersAfterTimeout() {
    var time = Date(timeIntervalSince1970: 0)
    var limits = [TimeInterval]()
    var warps = 0
    let arrival = Arrival(
        command: { _ in result("", status: 1) },
        focusCommand: { _, timeout in
            limits.append(timeout)
            time.addTimeInterval(1)
            return result("[{\"id\":42,\"index\":3}]")
        },
        currentDisplay: { 42 },
        warp: { _ in warps += 1; return true },
        now: { time }
    )
    #expect(throws: ArrivalError.deadlineExpired) { try arrival.arrive() }
    #expect(limits == [2, 1])
    #expect(warps == 2)
}

@Test
func passesRemainingDeadlineToArrivalQueries() throws {
    var recorded = [TimeInterval]()
    let deadline = Date().addingTimeInterval(0.5)
    let arrival = Arrival(
        command: { _ in result("", status: 1) },
        focusCommand: { arguments, timeout in
            recorded.append(timeout)
            if arguments == ["-m", "query", "--displays", "id,index"] {
                return result("[{\"id\":42,\"index\":3}]")
            }
            if arguments.count == 6 && arguments[2] == "--windows" {
                return result("", status: 1, error: "could not locate a window below the cursor.")
            }
            if arguments == ["-m", "query", "--spaces", "index,is-visible", "--display", "3"] {
                return result("[]")
            }
            return result("", status: 1, error: "unexpected command")
        },
        currentDisplay: { 42 },
        warp: { _ in true }
    )

    try arrival.arrive(until: deadline)

    #expect(!recorded.isEmpty)
    #expect(recorded.allSatisfy { $0 <= 0.5 && $0 > 0 })
}
