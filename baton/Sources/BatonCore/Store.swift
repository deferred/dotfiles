import Foundation

protocol DisplayRecord: Codable {
    static var file: String { get }
    var target: Identity { get }
    var valid: Bool { get }
}

struct Records<Value: DisplayRecord>: Decodable {
    var entries: [UUID: Value] = [:]
    var errors: [String] = []

    private struct Row: Decodable {
        enum Key: CodingKey { case target, uuid, serial }
        let uuid: UUID?
        let serial: String?
        let value: Value?

        init(from decoder: Decoder) throws {
            let target = try? decoder.container(keyedBy: Key.self).nestedContainer(keyedBy: Key.self, forKey: .target)
            uuid = try? target?.decode(UUID.self, forKey: .uuid)
            serial = try? target?.decode(String.self, forKey: .serial).lowercased()
            value = try? Value(from: decoder)
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let rows: [Row]
        if var list = try? decoder.unkeyedContainer() {
            var items: [Row] = []
            while !list.isAtEnd { items.append(try list.decode(Row.self)) }
            rows = items
        } else {
            rows = [try Row(from: decoder)]
        }
        let uuids = rows.compactMap(\.uuid)
        let serials = rows.compactMap(\.serial)
        for (index, row) in rows.enumerated() {
            let label = "\(Value.file) entry \(index + 1)"
            if uuids.count(where: { $0 == row.uuid }) > 1 || serials.count(where: { $0 == row.serial }) > 1 {
                errors.append("\(label): conflicting UUID or serial")
            } else if let value = row.value, value.valid {
                entries[value.target.uuid] = value
            } else {
                errors.append("\(label): invalid record")
            }
        }
    }

    func checked() throws -> [UUID: Value] {
        guard errors.isEmpty else { throw Failure(errors.joined(separator: "; ")) }
        return entries
    }
}

struct Store {
    var root = URL.applicationSupportDirectory.appending(path: "local.baton")
    var beforeWrite: (String) throws -> Void = { _ in }

    func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    }

    func load<T: Decodable>(_ name: String) throws -> T? {
        do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: root.appending(path: name))) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func save<T: Encodable>(_ value: T, _ name: String) throws {
        try beforeWrite(name)
        try prepare()
        let temp = root.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try JSONEncoder().encode(value).write(to: temp, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        guard rename(temp.path, root.appending(path: name).path) == 0 else { throw Failure("Cannot replace \(name)") }
    }

    func records<T: DisplayRecord>(_ type: T.Type) throws -> Records<T> {
        do { return try load(T.file) ?? Records<T>() }
        catch { throw Failure("Cannot read \(T.file): \(error)") }
    }

    func save<T: DisplayRecord>(_ entries: [UUID: T]) throws {
        _ = try records(T.self).checked()
        let values = entries.values.sorted { $0.target.uuid.uuidString < $1.target.uuid.uuidString }
        guard entries.allSatisfy({ $0.key == $0.value.target.uuid && $0.value.valid }),
              Set(values.map { $0.target.serial.lowercased() }).count == entries.count else {
            throw Failure("Invalid or conflicting records in \(T.file)")
        }
        if entries.isEmpty && T.file == Recovery.file {
            try beforeWrite(T.file)
            do { try FileManager.default.removeItem(at: root.appending(path: T.file)) }
            catch CocoaError.fileNoSuchFile {}
        } else { try save(values, T.file) }
    }

    func recovery() throws -> [UUID: Recovery] {
        try records(Recovery.self).checked()
    }
}
