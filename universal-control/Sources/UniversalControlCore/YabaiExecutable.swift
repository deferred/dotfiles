import Foundation

public enum YabaiExecutable {
    public static let candidates = [
        "/opt/homebrew/bin/yabai",
        "/usr/local/bin/yabai",
    ]

    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String {
        if let override = environment["UNIVERSAL_CONTROL_YABAI"], !override.isEmpty {
            return override
        }
        return candidates.first(where: isExecutable) ?? "yabai"
    }
}
