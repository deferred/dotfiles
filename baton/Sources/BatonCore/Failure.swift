import Foundation

enum DisplayError: LocalizedError, CustomStringConvertible, Equatable {
    case staleReading, recoveryPending, unverifiedDisplay

    var description: String {
        switch self {
        case .staleReading: "Stale input reading"
        case .recoveryPending: "Recovery already pending"
        case .unverifiedDisplay: "Cannot verify display. Run baton setup."
        }
    }

    var errorDescription: String? { description }
}

package struct Failure: Error, CustomStringConvertible {
    package let description: String
    package init(_ message: String) { description = message }
}
