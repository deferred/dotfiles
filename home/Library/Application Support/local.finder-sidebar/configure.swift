import Darwin
import Foundation

struct SidebarError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

final class SharedFileLists {
    private typealias CreateFunction = @convention(c) (
        CFAllocator?,
        CFString,
        CFTypeRef?
    ) -> Unmanaged<CFTypeRef>?
    private typealias SnapshotFunction = @convention(c) (
        CFTypeRef,
        UnsafeMutablePointer<UInt32>
    ) -> Unmanaged<CFArray>?
    private typealias InsertFunction = @convention(c) (
        CFTypeRef,
        OpaquePointer?,
        CFString?,
        CFTypeRef?,
        CFURL,
        CFDictionary?,
        CFArray?
    ) -> Unmanaged<CFTypeRef>?
    private typealias RemoveFunction = @convention(c) (CFTypeRef, CFTypeRef) -> OSStatus
    private typealias SetPropertyFunction = @convention(c) (CFTypeRef, CFString, CFTypeRef) -> OSStatus
    private typealias CopyItemPropertyFunction = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?

    private let favorites: CFTypeRef
    private let volumes: CFTypeRef
    private let lastItem: OpaquePointer
    private let snapshotFunction: SnapshotFunction
    private let insertFunction: InsertFunction
    private let removeFunction: RemoveFunction
    private let setPropertyFunction: SetPropertyFunction
    private let copyItemPropertyFunction: CopyItemPropertyFunction

    init() throws {
        let handle = try Self.openCoreServices()
        let create = try Self.loadSymbol("LSSharedFileListCreate", from: handle, as: CreateFunction.self)
        snapshotFunction = try Self.loadSymbol("LSSharedFileListCopySnapshot", from: handle, as: SnapshotFunction.self)
        insertFunction = try Self.loadSymbol("LSSharedFileListInsertItemURL", from: handle, as: InsertFunction.self)
        removeFunction = try Self.loadSymbol("LSSharedFileListItemRemove", from: handle, as: RemoveFunction.self)
        setPropertyFunction = try Self.loadSymbol("LSSharedFileListSetProperty", from: handle, as: SetPropertyFunction.self)
        copyItemPropertyFunction = try Self.loadSymbol(
            "LSSharedFileListItemCopyProperty",
            from: handle,
            as: CopyItemPropertyFunction.self
        )
        lastItem = try Self.loadLastItem(from: handle)
        favorites = try Self.openList("com.apple.LSSharedFileList.FavoriteItems", named: "Finder favorites", using: create)
        volumes = try Self.openList("com.apple.LSSharedFileList.FavoriteVolumes", named: "Finder locations", using: create)
    }

    func replaceFavorites(with items: [(name: String, url: URL)]) throws {
        try removeAllFavorites()

        for item in items {
            try addFavorite(item)
        }
    }

    func setVolumeProperty(_ key: String, to value: Bool) throws {
        let property: CFTypeRef = value ? kCFBooleanTrue : kCFBooleanFalse
        guard setPropertyFunction(volumes, key as CFString, property) == noErr else {
            throw SidebarError(message: "Could not set Finder location property: \(key)")
        }
    }

    func showSpecialLocation(_ identifier: String, url: URL) throws {
        if let item = try findSpecialLocation(identifier) {
            guard isHidden(item) else {
                return
            }
            try removeSpecialLocation(item, identifier: identifier)
        }

        try addSpecialLocation(identifier, url: url)
    }

    private static func openCoreServices() throws -> UnsafeMutableRawPointer {
        let path = "/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            throw SidebarError(message: "Could not load CoreServices")
        }
        return handle
    }

    private static func loadSymbol<T>(
        _ name: String,
        from handle: UnsafeMutableRawPointer,
        as type: T.Type
    ) throws -> T {
        guard let pointer = dlsym(handle, name) else {
            throw SidebarError(message: "CoreServices symbol is unavailable: \(name)")
        }
        return unsafeBitCast(pointer, to: type)
    }

    private static func loadLastItem(from handle: UnsafeMutableRawPointer) throws -> OpaquePointer {
        guard let pointer = dlsym(handle, "kLSSharedFileListItemLast"),
              let item = OpaquePointer(bitPattern: pointer.assumingMemoryBound(to: UInt.self).pointee)
        else {
            throw SidebarError(message: "The final-item marker is unavailable")
        }
        return item
    }

    private static func openList(
        _ identifier: String,
        named name: String,
        using create: CreateFunction
    ) throws -> CFTypeRef {
        guard let list = create(nil, identifier as CFString, nil)?.takeRetainedValue() else {
            throw SidebarError(message: "Could not open \(name)")
        }
        return list
    }

    private func removeAllFavorites() throws {
        for item in try snapshot(of: favorites) {
            guard removeFunction(favorites, item) == noErr else {
                throw SidebarError(message: "Could not remove a Finder favorite")
            }
        }
    }

    private func addFavorite(_ item: (name: String, url: URL)) throws {
        guard insertFunction(
            favorites,
            lastItem,
            item.name as CFString,
            nil,
            item.url as CFURL,
            nil,
            nil
        )?.takeRetainedValue() != nil else {
            throw SidebarError(message: "Could not add Finder favorite: \(item.name)")
        }
    }

    private func findSpecialLocation(_ identifier: String) throws -> CFTypeRef? {
        let key = "com.apple.LSSharedFileList.SpecialItemIdentifier"
        return try snapshot(of: volumes).first { item in
            (itemProperty(key, for: item) as? String) == identifier
        }
    }

    private func isHidden(_ item: CFTypeRef) -> Bool {
        let key = "com.apple.LSSharedFileList.ItemVisibility"
        return (itemProperty(key, for: item) as? String) == "NeverVisible"
    }

    private func removeSpecialLocation(_ item: CFTypeRef, identifier: String) throws {
        guard removeFunction(volumes, item) == noErr else {
            throw SidebarError(message: "Could not show Finder location: \(identifier)")
        }
    }

    private func addSpecialLocation(_ identifier: String, url: URL) throws {
        let key = "com.apple.LSSharedFileList.SpecialItemIdentifier" as CFString
        let properties = [key: identifier as CFString] as CFDictionary
        guard insertFunction(
            volumes,
            lastItem,
            nil,
            nil,
            url as CFURL,
            properties,
            nil
        )?.takeRetainedValue() != nil else {
            throw SidebarError(message: "Could not show Finder location: \(identifier)")
        }
    }

    private func itemProperty(_ key: String, for item: CFTypeRef) -> CFTypeRef? {
        copyItemPropertyFunction(item, key as CFString)?.takeRetainedValue()
    }

    private func snapshot(of list: CFTypeRef) throws -> [CFTypeRef] {
        var seed: UInt32 = 0
        guard let snapshot = snapshotFunction(list, &seed)?.takeRetainedValue() else {
            throw SidebarError(message: "Could not read Finder sidebar items")
        }
        return snapshot as [CFTypeRef]
    }
}

let home = FileManager.default.homeDirectoryForCurrentUser
let favorites: [(name: String, url: URL)] = [
    ("Applications", URL(fileURLWithPath: "/Applications", isDirectory: true)),
    ("Desktop", home.appendingPathComponent("Desktop", isDirectory: true)),
    ("Downloads", home.appendingPathComponent("Downloads", isDirectory: true)),
    ("tmp", URL(fileURLWithPath: "/tmp", isDirectory: true)),
]
let volumeProperties: [(key: String, enabled: Bool)] = [
    ("com.apple.LSSharedFileList.FavoriteVolumes.ShowCloudStorage", true),
    ("com.apple.LSSharedFileList.FavoriteVolumes.ComputerIsVisible", false),
    ("com.apple.LSSharedFileList.FavoriteVolumes.ShowHardDrives", true),
    ("com.apple.LSSharedFileList.FavoriteVolumes.ShowExternalVolumes", true),
    ("com.apple.LSSharedFileList.FavoriteVolumes.ShowEjectableVolumes", true),
    ("com.apple.LSSharedFileList.FavoriteVolumes.ShowBonjour", true),
    ("com.apple.LSSharedFileList.FavoriteVolumes.ShowNetworkVolumes", true),
]
let specialLocations: [(identifier: String, url: URL)] = [
    ("com.apple.LSSharedFileList.IsICloudDrive", URL(string: "x-apple-finder:icloud")!),
    ("com.apple.LSSharedFileList.IsHome", home),
    ("com.apple.LSSharedFileList.IsMeetingRoom", URL(string: "nwnode://domain-AirDrop")!),
    ("com.apple.LSSharedFileList.IsTrash", URL(string: "x-finder:Trash")!),
]

do {
    let lists = try SharedFileLists()
    try lists.replaceFavorites(with: favorites)
    for property in volumeProperties {
        try lists.setVolumeProperty(property.key, to: property.enabled)
    }
    for location in specialLocations {
        try lists.showSpecialLocation(location.identifier, url: location.url)
    }
    print("Finder sidebar configured")
} catch {
    FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
