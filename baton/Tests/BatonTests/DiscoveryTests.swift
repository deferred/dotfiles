import Foundation
import Testing
@testable import BatonCore

let target = Identity(vendor: 10, model: 20, serial: "A42", uuid: UUID())
let second = Identity(vendor: 10, model: 20, serial: "B43", uuid: UUID())
let dedicated = Identity(vendor: 10, model: 20, serial: "C44", uuid: UUID())
let panel = Screen(id: 1, uuid: UUID(), builtin: true, active: true)
let internalDisplay = Identity(vendor: 10, model: 20, serial: "P41", uuid: panel.uuid)
let external = Screen(id: 2, uuid: target.uuid, builtin: false, active: true)
let direct = """
[1] Acer
 - Product name: Acer
 - Vendor: 10 (0xa)
 - Model: 20 (0x14)
 - AN Serial: A42
"""
let desktop = direct + "\n - Display ID: 2\n - System UUID: \(target.uuid)"

@Test func reorderedDisplays() throws {
    let rig = Rig(multiple: true)
    let discovery = rig.control.discovery
    #expect(try discovery.candidates().map(\.target) == [target, second, dedicated])
    rig.displays.reverse()
    #expect(try discovery.candidates().map(\.target) == [dedicated, second, target])
    rig[second].inputs = ["19"]
    #expect(try discovery.input(second) == 19)
    #expect(rig.reads == [second.serial])
    rig[second].serial = "a42"
    #expect(try discovery.candidates().map(\.target) == [dedicated])
    rig[dedicated].desktopUUID = UUID()
    #expect(try discovery.candidates().isEmpty)
}

@Test func discovery() throws {
    let other = direct.replacingOccurrences(of: "A42", with: "B43")
    var all = other + "\n" + direct
    var online = desktop + "\n" + other
    let discovery = Discovery(run: { _, args in args.contains("all") ? all : online }, screens: { [panel, external] })
    #expect(try discovery.candidates().map(\.target) == [target])
    for bad in [direct + "\n" + direct, direct.replacingOccurrences(of: "20", with: "21"), ""] {
        all = bad
        #expect(try discovery.candidates().isEmpty)
    }
    all = direct
    for bad in [desktop + "\n" + desktop, desktop.replacingOccurrences(of: "ID: 2", with: "ID: 1"),
                desktop.replacingOccurrences(of: target.uuid.uuidString, with: UUID().uuidString)] {
        online = bad
        #expect(try discovery.candidates().isEmpty)
    }
    for bad in ["", "00000", "unknown", "--"] {
        all = direct.replacingOccurrences(of: "A42", with: bad)
        online = desktop.replacingOccurrences(of: "A42", with: bad)
        #expect(try discovery.candidates().isEmpty)
    }
    all = "garbage"
    #expect(throws: Failure.self) { try discovery.candidates() }
}

@Test func boundedTools() throws {
    #expect(try Tool.run("printf", ["%s", "a b;$"]) == "a b;$")
    #expect(throws: Failure.self) { try Tool.run("sleep", ["2"], timeout: 0.05) }
    #expect(try Tool.run("sh", ["-c", "printf warning >&2; printf 17"]) == "17")
    let failure = #expect(throws: Failure.self) {
        try Tool.run("sh", ["-c", "printf '%s' \"$0\" >&2; exit 7", "disconnected"])
    }
    #expect(failure?.description.contains("failed (exit 7): disconnected") == true)
}

@Test func toolsReleaseDescriptors() throws {
    func descriptors() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
    }
    _ = try Tool.run("printf", ["warm"])
    let start = descriptors()
    for _ in 0..<100 { _ = try Tool.run("printf", ["x"]) }
    #expect(descriptors() - start < 100)
}
