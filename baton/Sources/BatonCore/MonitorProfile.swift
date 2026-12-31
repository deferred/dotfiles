import Foundation

struct MonitorProfile: DisplayRecord, Equatable {
    static let file = "profile.json"
    let target: Identity
    let here: UInt16
    let away: [UInt16]
    var needsSetup = false

    var valid: Bool {
        target.valid && !away.isEmpty && !away.contains(here) && Set(away).count == away.count
    }

    static func load(_ store: Store) throws -> [UUID: Self] {
        try store.records(Self.self).checked()
    }
}

extension MonitorProfile {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        target = try fields.decode(Identity.self, forKey: .target)
        here = try fields.decode(UInt16.self, forKey: .here)
        if decoder.codingPath.isEmpty, let one = try? fields.decode(UInt16.self, forKey: .away) {
            away = [one]
            needsSetup = fields.contains(.needsSetup) ? try fields.decode(Bool.self, forKey: .needsSetup) : false
        } else {
            away = try fields.decode([UInt16].self, forKey: .away)
            needsSetup = try fields.decode(Bool.self, forKey: .needsSetup)
        }
    }
}
