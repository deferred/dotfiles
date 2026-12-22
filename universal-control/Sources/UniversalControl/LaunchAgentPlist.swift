import Darwin
import Foundation
import UniversalControlCore

enum LaunchAgentPlist {
    static func dictionary(at url: URL) -> [String: Any]? {
        guard FileMetadata.isRegular(at: url),
              let data = try? Data(contentsOf: url),
              let value = try? PropertyListSerialization.propertyList(from: data, format: nil)
        else { return nil }
        return value as? [String: Any]
    }

    static func matches(_ url: URL, label: String, arguments: [String]) -> Bool {
        guard let dictionary = dictionary(at: url) else { return false }
        return matches(dictionary, label: label, arguments: arguments)
    }

    static func matches(_ dictionary: [String: Any], label: String, arguments: [String]) -> Bool {
        dictionary["Label"] as? String == label &&
            dictionary["ProgramArguments"] as? [String] == arguments &&
            (dictionary["Program"] == nil || dictionary["Program"] as? String == arguments.first)
    }

    static func matchesHandoff(_ url: URL, helper: String, uid: uid_t) -> Bool {
        guard let dictionary = dictionary(at: url) else { return false }
        return matchesHandoff(dictionary, helper: helper, uid: uid)
    }

    static func matchesHandoff(_ dictionary: [String: Any], helper: String, uid: uid_t) -> Bool {
        let arguments = [helper, "serve", String(uid)]
        guard matches(dictionary, label: RuntimePaths.handoffLabel, arguments: arguments),
              dictionary["KeepAlive"] as? Bool == true,
              dictionary["ProcessType"] as? String == "Interactive",
              let sockets = dictionary["Sockets"] as? [String: Any],
              let control = sockets["Control"] as? [String: Any],
              control["SockPathName"] as? String == "/var/run/\(RuntimePaths.handoffLabel).sock",
              control["SockPathOwner"] as? Int == Int(uid),
              control["SockPathMode"] as? Int == 0o600
        else { return false }
        return true
    }
}
