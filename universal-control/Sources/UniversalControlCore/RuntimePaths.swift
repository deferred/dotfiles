import Foundation

public enum PeerDirection: String, CaseIterable, Sendable {
    case west
    case east

    public var opposite: PeerDirection { self == .west ? .east : .west }
}

public struct RuntimePaths: Sendable {
    public let home: URL
    public let systemRoot: URL
    public static let receiverLabel = "local.universal-control.receiver"
    public static let handoffLabel = "local.universal-control.handoff"
    public static let receiverExecutable = receiverLabel

    public static func centerPlistData(executable: String) throws -> Data {
        let label = receiverLabel
        let plist: [String: Any] = [
            "AssociatedBundleIdentifiers": [label],
            "Label": label,
            "KeepAlive": true,
            "ProgramArguments": [executable, "listen"],
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    public init(home: URL? = nil, systemRoot: URL? = nil) {
        let environmentHome = ProcessInfo.processInfo.environment["HOME"]
            .map { URL(fileURLWithPath: $0) }
        self.home = (home ?? environmentHome ?? URL(fileURLWithPath: NSHomeDirectory())).standardizedFileURL
        self.systemRoot = (systemRoot ?? URL(fileURLWithPath: "/")).standardizedFileURL
    }

    public var runtimeDirectory: URL {
        home.appendingPathComponent("Library/Application Support/universal-control", isDirectory: true)
    }

    public var centerApp: URL {
        runtimeDirectory.appendingPathComponent("universal-control-receiver.app", isDirectory: true)
    }

    public var centerBinary: URL {
        centerApp.appendingPathComponent("Contents/MacOS/\(Self.receiverExecutable)")
    }

    public var centerPlist: URL {
        home.appendingPathComponent("Library/LaunchAgents/\(Self.receiverLabel).plist")
    }

    public var handoffClient: URL {
        runtimeDirectory.appendingPathComponent("universal-control-handoff-client")
    }

    public var handoffPlist: URL {
        systemPath("/Library/LaunchDaemons/\(Self.handoffLabel).plist")
    }

    public var handoffHelper: URL {
        systemPath("/Library/PrivilegedHelperTools/\(Self.handoffLabel)")
    }

    public var handoffSocket: URL {
        systemPath("/private/var/run/\(Self.handoffLabel).sock")
    }

    public func peerURL(for direction: PeerDirection) -> URL {
        runtimeDirectory.appendingPathComponent("universal-control-center-\(direction.rawValue)")
    }

    public func systemPath(_ path: String) -> URL {
        let relative = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return systemRoot.appendingPathComponent(relative)
    }
}
