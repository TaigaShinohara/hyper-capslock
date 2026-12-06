import Darwin
import Testing
@testable import HyperCapsLockCore

@MainActor
@Suite("Termination signal monitor", .serialized)
struct TerminationSignalMonitorTests {
    @Test("A signal runs the handler on the main actor instead of killing the process; repeats are flagged")
    func deliversThroughDispatchSource() async {
        var events: [(Int32, Bool)] = []
        let monitor = TerminationSignalMonitor(signals: [SIGUSR1]) { number, isRepeat in
            events.append((number, isRepeat))
        }
        defer { monitor.cancel() }
        kill(getpid(), SIGUSR1)
        await waitUntil { events.count >= 1 }
        kill(getpid(), SIGUSR1)
        await waitUntil { events.count >= 2 }
        #expect(events.map(\.0) == [SIGUSR1, SIGUSR1])
        #expect(events.map(\.1) == [false, true])
    }

    @Test("Each monitored signal is routed, and cancel restores the default action")
    func routesEachSignalAndRestoresDefault() async {
        var received: [Int32] = []
        let monitor = TerminationSignalMonitor(signals: [SIGUSR1, SIGUSR2]) { number, _ in
            received.append(number)
        }
        kill(getpid(), SIGUSR2)
        await waitUntil { received.count >= 1 }
        monitor.cancel()
        #expect(received == [SIGUSR2])
        var action = sigaction()
        sigaction(SIGUSR2, nil, &action)
        #expect(action.__sigaction_u.__sa_handler == nil)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
