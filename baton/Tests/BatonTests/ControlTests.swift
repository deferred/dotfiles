import Foundation
import Testing
@testable import BatonCore

final class Rig {
    let store = Store(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    var on = true
    var connected = true
    var builtIn = true
    var open: Bool? = true
    var writes: [String] = []
    var inputs: [String] = []
    var timeout = false
    var readHook: () -> Void = {}
    deinit { try? FileManager.default.removeItem(at: store.root) }

    func tool(_ name: String, _ args: [String]) throws -> String {
        if name == "aspace" {
            #expect(args[1] == target.uuid.uuidString)
            writes.append(args[0])
            on = args[0] == "enable"
            if timeout { throw Failure("timeout") }
            return ""
        }
        #expect(name == "m1ddc")
        if args.starts(with: ["display", "list"]) {
            guard connected else { return "" }
            return args.contains("all") ? direct : (on ? desktop : "")
        }
        #expect(args == ["--read-wait", "100", "display", "serial=A42", "get", "input"])
        readHook()
        guard !inputs.isEmpty else { throw Failure("read failed") }
        return inputs.removeFirst()
    }

    var control: DisplayControl {
        let discovery = Discovery(run: tool, screens: { [self] in
            (builtIn ? [panel] : []) + (connected && on ? [external] : [])
        })
        return DisplayControl(discovery: discovery, store: store, lidOpen: { self.open })
    }
}

@Test func verifiedRecovery() throws {
    let rig = Rig()
    try rig.control.disable(target)
    #expect(try rig.store.recovery()?.state == .disabled)
    for (name, mode) in [("", 0o700), ("recovery.json", 0o600)] {
        let attributes = try FileManager.default.attributesOfItem(atPath: rig.store.root.appending(path: name).path)
        #expect(attributes[.posixPermissions] as? Int == mode)
    }
    rig.connected = false
    #expect(throws: Failure.self) { try rig.control.restore() }
    rig.connected = true
    try rig.control.restore()
    #expect(try rig.store.recovery() == nil)
    #expect(rig.writes == ["disable", "enable"])
}

@Test func lidClosesBeforeDisable() throws {
    let rig = Rig()
    var control = rig.control
    control.lidOpen = { (try? rig.store.recovery()) == nil }
    #expect(throws: Failure.self) { try control.disable(target) }
    #expect(try rig.store.recovery() == nil)
    #expect(rig.writes.isEmpty)
}

@Test func unsafeChanges() throws {
    let rig = Rig()
    for state: Bool? in [false, nil, true] {
        rig.open = state
        rig.builtIn = state != true
        #expect(throws: Failure.self) { try rig.control.disable(target) }
    }
    rig.builtIn = true
    let stale = Identity(vendor: 10, model: 20, serial: "A42", uuid: UUID())
    #expect(throws: Failure.self) { try rig.control.disable(stale) }
    var broken = rig.control
    broken.store.root = URL(filePath: "/dev/null/baton")
    #expect(throws: (any Error).self) { try broken.disable(target) }
    #expect(rig.writes.isEmpty)
    rig.timeout = true
    #expect(throws: Failure.self) { try rig.control.disable(target) }
    #expect(throws: Failure.self) { try rig.control.restore() }
    #expect(try rig.store.recovery()?.state == .pending)
    #expect(rig.writes == ["disable"])
}
