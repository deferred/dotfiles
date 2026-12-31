import Foundation
import Synchronization

final class Events: Sendable {
    struct State: Sendable {
        var stopped = false
        var sleeping = false
        var generation = 0
    }
    private let state = Mutex(State())
    var snapshot: State { state.withLock { $0 } }
    func change(sleeping: Bool? = nil, stop: Bool = false) {
        state.withLock {
            if let sleeping { $0.sleeping = sleeping }
            if stop { $0.stopped = true }
            $0.generation += 1
        }
    }

    func signals() -> [DispatchSourceSignal] {
        [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { self.change(stop: true) }
            source.resume()
            return source
        }
    }
}
