import AppKit
import Darwin
import Foundation
import UniversalControlCore

private final class LaunchResult: @unchecked Sendable {
    var error: Error?
}

enum CenterLauncherError: Error, LocalizedError {
    case expired
    case receiptCreationFailed
    case launchFailed
    case invalidReceipt
    case timedOut

    var errorDescription: String? {
        switch self {
        case .expired: "the receiver request deadline expired"
        case .receiptCreationFailed: "could not create a private receiver receipt"
        case .launchFailed: "could not launch Universal Control Receiver"
        case .invalidReceipt: "the receiver returned an invalid receipt"
        case .timedOut: "the receiver request timed out"
        }
    }
}

struct CenterLauncher {
    private let paths: RuntimePaths
    private let launch: ([String]) throws -> Void

    init(paths: RuntimePaths = RuntimePaths()) {
        self.paths = paths
        launch = { arguments in
            let configuration = Self.openConfiguration(arguments: arguments)
            let result = LaunchResult()
            let semaphore = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: paths.centerApp, configuration: configuration) { _, error in
                result.error = error
                semaphore.signal()
            }
            guard semaphore.wait(timeout: .now() + 2) == .success, result.error == nil else {
                throw CenterLauncherError.launchFailed
            }
        }
    }

    init(paths: RuntimePaths, launch: @escaping ([String]) throws -> Void) {
        self.paths = paths
        self.launch = launch
    }

    static func openConfiguration(arguments: [String]) -> NSWorkspace.OpenConfiguration {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = false
        configuration.createsNewApplicationInstance = true
        return configuration
    }

    @discardableResult
    func request(_ action: CenterAction, peer: Peer, deadline: Date) throws -> CenterResult {
        guard deadline > Date() else { throw CenterLauncherError.expired }
        let token = UUID().uuidString
        let receipt = try makeReceipt()
        defer { try? FileManager.default.removeItem(at: receipt) }
        let arguments = [
            "request",
            action.rawValue,
            peer.direction.rawValue,
            receipt.path,
            token,
            String(deadline.timeIntervalSince1970),
        ]
        try launch(arguments)
        while Date() < deadline {
            if let data = try? Data(contentsOf: receipt), !data.isEmpty {
                if data == CenterResult.completed.receipt(token: token) { return .completed }
                if action.isMove, data == CenterResult.edge.receipt(token: token) { return .edge }
                throw CenterLauncherError.invalidReceipt
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        throw CenterLauncherError.timedOut
    }

    private func makeReceipt() throws -> URL {
        let receipt = FileManager.default.temporaryDirectory
            .appendingPathComponent("universal-control-\(UUID().uuidString).receipt")
        let descriptor = open(receipt.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw CenterLauncherError.receiptCreationFailed }
        close(descriptor)
        return receipt
    }
}
