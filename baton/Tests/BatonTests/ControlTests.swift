import Foundation
import Testing
@testable import BatonCore

final class Rig {
    final class Display {
        let id: UInt32
        let uuid: UUID
        var desktopUUID: UUID
        var serial: String
        var connected = true
        var active = true
        var on = true
        var inputs: [String] = []

        init(_ identity: Identity, _ id: UInt32) {
            self.id = id
            uuid = identity.uuid
            desktopUUID = uuid
            serial = identity.serial
        }

        var row: String { direct.replacingOccurrences(of: "A42", with: serial) }
        var desktopRow: String { row + "\n - Display ID: \(id)\n - System UUID: \(desktopUUID)" }
        var screen: Screen { Screen(id: id, uuid: uuid, builtin: uuid == panel.uuid, active: active) }
    }

    var displays = [Display(internalDisplay, 1), Display(target, 2)]
    init(multiple: Bool = false) {
        if multiple { displays += [Display(second, 3), Display(dedicated, 4)] }
    }
    subscript(_ identity: Identity) -> Display { displays.first { $0.uuid == identity.uuid }! }
    let store = Store(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
    var on: Bool { get { self[target].on } set { self[target].on = newValue } }
    var connected: Bool { get { self[target].connected } set { self[target].connected = newValue } }
    var builtIn: Bool { get { self[internalDisplay].connected } set { self[internalDisplay].connected = newValue } }
    var open: Bool? = true
    var actions: [(command: String, uuid: UUID)] = []
    var writes: [String] { actions.map(\.command) }
    var reads: [String] = []
    var inputs: [String] { get { self[target].inputs } set { self[target].inputs = newValue } }
    var timeout = false
    var readHook: () -> Void = {}
    deinit { try? FileManager.default.removeItem(at: store.root) }

    func tool(_ name: String, _ args: [String]) throws -> String {
        if name == "aspace" {
            guard let display = displays.first(where: { $0.uuid.uuidString == args[1] }) else { throw Failure("UUID") }
            actions.append((args[0], display.uuid))
            #expect(display.uuid == target.uuid || display.uuid == second.uuid)
            display.on = args[0] == "enable"
            if timeout { throw Failure("timeout") }
            return ""
        }
        #expect(name == "m1ddc")
        if args.starts(with: ["display", "list"]) {
            let live = displays.filter(\.connected)
            let rows = args.contains("all") ? live.reversed().map(\.row) : live.filter(\.on).map(\.desktopRow)
            return rows.joined(separator: "\n")
        }
        guard let display = displays.first(where: { "serial=\($0.serial)" == args[3] }) else { throw Failure("Serial") }
        #expect(args == ["--read-wait", "100", "display", "serial=\(display.serial)", "get", "input"])
        reads.append(display.serial)
        readHook()
        guard !display.inputs.isEmpty else { throw Failure("read failed") }
        return display.inputs.removeFirst()
    }

    var control: DisplayControl {
        let discovery = Discovery(run: tool, screens: { [self] in
            displays.filter { $0.connected && $0.on }.map(\.screen)
        })
        return DisplayControl(discovery: discovery, store: store, lidOpen: { self.open })
    }
}

@Test func verifiedRecovery() throws {
    let rig = Rig()
    try rig.control.disable(target)
    #expect(try rig.store.recovery()[target.uuid]?.state == .disabled)
    for (name, mode) in [("", 0o700), ("recovery.json", 0o600)] {
        let attributes = try FileManager.default.attributesOfItem(atPath: rig.store.root.appending(path: name).path)
        #expect(attributes[.posixPermissions] as? Int == mode)
    }
    rig.connected = false
    #expect(throws: Failure.self) { try rig.control.restore() }
    rig.connected = true
    try rig.control.restore()
    #expect(try rig.store.recovery().isEmpty)
    #expect(rig.writes == ["disable", "enable"])
}

@Test func lidClosesBeforeDisable() throws {
    let rig = Rig()
    var control = rig.control
    control.lidOpen = { (try? rig.store.recovery().isEmpty) == true }
    #expect(throws: Failure.self) { try control.disable(target) }
    #expect(try rig.store.recovery().isEmpty)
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
    #expect(throws: DisplayError.unverifiedDisplay) { try rig.control.disable(stale) }
    var broken = rig.control
    broken.store.root = URL(filePath: "/dev/null/baton")
    #expect(throws: (any Error).self) { try broken.disable(target) }
    #expect(rig.writes.isEmpty)
    rig.timeout = true
    #expect(throws: Failure.self) { try rig.control.disable(target) }
    #expect(throws: Failure.self) { try rig.control.restore() }
    #expect(try rig.store.recovery()[target.uuid]?.state == .pending)
    #expect(rig.writes == ["disable"])
}

struct LegacyRecovery: Codable {
    let target: Identity
    let state: Recovery.State
}

@Test func independentRecovery() throws {
    let rig = Rig(multiple: true)
    try rig.control.disable(target, purpose: .setup)
    rig[internalDisplay].active = false
    #expect(throws: Failure.self) { try rig.control.disable(second) }
    rig[internalDisplay].active = true
    #expect(throws: DisplayError.unverifiedDisplay) { try rig.control.disable(internalDisplay) }
    try rig.control.disable(second)
    #expect(try rig.store.recovery()[target.uuid]?.purpose == .setup)
    let changed = Identity(vendor: 1, model: 20, serial: target.serial, uuid: target.uuid)
    #expect(throws: Failure.self) { try rig.control.restore(changed) }
    rig.open = false
    try rig.control.restore(second)
    #expect(try rig.store.recovery().count == 1)
    try rig.control.restore(target)
    #expect(rig.actions.map(\.uuid) == [target.uuid, second.uuid, second.uuid, target.uuid])
}

@Test func failedClearAndRollback() throws {
    let rig = Rig(multiple: true)
    let old = LegacyProfile(target: target, here: 1, away: 2)
    try rig.store.save(old, MonitorProfile.file)
    try rig.store.save(LegacyRecovery(target: target, state: .disabled), Recovery.file)
    rig.on = false
    var profiles = try MonitorProfile.load(rig.store)
    profiles[second.uuid] = MonitorProfile(target: second, here: 4, away: [5])
    try rig.store.save(profiles)
    try rig.control.disable(second)
    var control = rig.control
    control.store.beforeWrite = { _ in throw Failure("disk full") }
    #expect(throws: Failure.self) { try control.restore(target) }
    control.store.beforeWrite = { _ in }
    #expect(throws: Failure.self) { try control.disable(target) }
    try rig.control.restore()
    #expect(rig.actions.map(\.uuid) == [second.uuid, target.uuid, second.uuid])
    try rig.store.save(old, MonitorProfile.file)
    let loaded: LegacyProfile? = try rig.store.load(MonitorProfile.file)
    let recovery: LegacyRecovery? = try rig.store.load(Recovery.file)
    #expect(loaded == old)
    #expect(recovery == nil)
}

@Test func recoveryFormats() throws {
    let rig = Rig()
    try rig.store.save(LegacyRecovery(target: target, state: .disabled), Recovery.file)
    let path = rig.store.root.appending(path: Recovery.file)
    let original = try Data(contentsOf: path)
    let record = Recovery(target: target, state: .disabled, purpose: .watch)
    #expect(try rig.store.recovery() == [target.uuid: record])
    #expect(try Data(contentsOf: path) == original)
    let sibling = Recovery(target: second, state: .pending, purpose: .setup)
    let entries = [target.uuid: record, second.uuid: sibling]
    try rig.store.save(entries)
    #expect(try rig.store.recovery() == entries)
    for bad in [Identity(vendor: 0, model: 20, serial: "a42", uuid: UUID()),
                Identity(vendor: 0, model: 20, serial: "D45", uuid: target.uuid)] {
        try rig.store.save([record, sibling, Recovery(target: bad, state: .pending, purpose: .watch)], Recovery.file)
        let bytes = try Data(contentsOf: path)
        let damaged = try rig.store.records(Recovery.self)
        #expect(damaged.entries == [second.uuid: sibling])
        #expect(damaged.errors.count == 2)
        #expect(throws: Failure.self) { try rig.store.save(entries) }
        #expect(try Data(contentsOf: path) == bytes)
    }
}
