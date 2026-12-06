import CoreGraphics
import Foundation
import HyperCapsLockCore
import Testing
@testable import HyperCapsLockApp

/// 実機のイベントタップ（アクセシビリティ権限）なしで、タップ専用スレッドの動作を検証する。
/// 本物の mach port と RunLoop ソースを使い、タップの有効化だけを記録用の偽物に差し替える。
private final class FakeTapBackend: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false
    private(set) var enableCalls: [(enabled: Bool, onMainThread: Bool, thread: Thread)] = []
    var failToCreate = false

    var backend: EventTapService.TapBackend {
        EventTapService.TapBackend(
            create: { [self] _ in
                if failToCreate { return nil }
                return CFMachPortCreate(kCFAllocatorDefault, { _, _, _, _ in }, nil, nil)
            },
            enable: { [self] _, flag in
                lock.lock()
                enabled = flag
                enableCalls.append((flag, Thread.isMainThread, Thread.current))
                lock.unlock()
            },
            isEnabled: { [self] _ in
                lock.lock()
                defer { lock.unlock() }
                return enabled
            }
        )
    }

    func calls() -> [(enabled: Bool, onMainThread: Bool, thread: Thread)] {
        lock.lock()
        defer { lock.unlock() }
        return enableCalls
    }
}

private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 0.005)
    }
    return condition()
}

private func keyDown(_ code: Int) throws -> CGEvent {
    try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true))
}

@Test("タップはメインではなく専用の高優先度スレッドで有効化され、stop でスレッドが終わる")
func tapRunsOnDedicatedThreadAndStopJoinsIt() throws {
    let fake = FakeTapBackend()
    let service = EventTapService(backend: fake.backend, requiresAccessibility: false)
    #expect(service.start())
    let thread = try #require(service.tapThreadForTesting)
    #expect(service.isListening)
    #expect(thread.name == "HyperCapsLock.EventTap")
    #expect(thread.qualityOfService == .userInteractive)
    #expect(thread.isExecuting)

    let enable = try #require(fake.calls().first)
    #expect(enable.enabled && !enable.onMainThread)
    #expect(enable.thread === thread)

    service.stop()
    #expect(!service.isListening)
    #expect(service.tapThreadForTesting == nil)
    #expect(waitUntil { thread.isFinished })
}

@Test("start と stop を繰り返してもスレッドが残らず、二重 start は同じスレッドを使う")
func repeatedStartStopLeavesNoThreads() throws {
    let fake = FakeTapBackend()
    let service = EventTapService(backend: fake.backend, requiresAccessibility: false)
    var threads: [Thread] = []
    for _ in 0..<25 {
        #expect(service.start())
        let thread = try #require(service.tapThreadForTesting)
        #expect(service.start())
        #expect(service.tapThreadForTesting === thread)
        threads.append(thread)
        service.stop()
        service.stop()
    }
    #expect(waitUntil { threads.allSatisfy(\.isFinished) })
}

@Test("タップを作れないときはスレッドを起こさず false を返す")
func failedCreationStartsNoThread() {
    let fake = FakeTapBackend()
    fake.failToCreate = true
    let service = EventTapService(backend: fake.backend, requiresAccessibility: false)
    #expect(!service.start())
    #expect(service.tapThreadForTesting == nil)
    #expect(!service.isListening)
    service.stop()
}

@Test(arguments: [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput])
func disabledTapIsReenabledOnlyWhileRunning(_ reason: CGEventType) throws {
    let fake = FakeTapBackend()
    let service = EventTapService(backend: fake.backend, requiresAccessibility: false)
    service.updateConfig(HyperConfig(isEnabled: true))
    #expect(service.start())
    let event = try keyDown(KeyCodeCatalog.a)

    let before = fake.calls().count
    #expect(service.handleCGEvent(type: reason, event: event) != nil)
    let after = fake.calls()
    #expect(after.count == before + 1 && after.last?.enabled == true)

    service.stop()
    let stopped = fake.calls().count
    _ = service.handleCGEvent(type: reason, event: event)
    #expect(fake.calls().count == stopped)
}

@Test("メインスレッドが止まっていても、別スレッドからのタップ処理は完了する")
@MainActor
func eventHandlingDoesNotNeedTheMainThread() throws {
    let fake = FakeTapBackend()
    let service = EventTapService(backend: fake.backend, requiresAccessibility: false)
    service.updateConfig(HyperConfig(isEnabled: true))
    #expect(service.start())
    let trigger = try keyDown(KeyCodeCatalog.f20)
    let letter = try keyDown(KeyCodeCatalog.a)
    nonisolated(unsafe) let triggerEvent = trigger
    nonisolated(unsafe) let letterEvent = letter
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var results: [Bool] = []
    Thread.detachNewThread {
        // メインスレッドが塞がっている間に処理される。
        results.append(service.handleCGEvent(type: .keyDown, event: triggerEvent) == nil)
        results.append(service.handleCGEvent(type: .keyDown, event: letterEvent) == nil)
        done.signal()
    }
    // メインスレッドを 300ms 塞ぐ。タップ側はその間も進む。
    let started = Date()
    Thread.sleep(forTimeInterval: 0.3)
    #expect(done.wait(timeout: .now() + 2) == .success)
    #expect(Date().timeIntervalSince(started) < 1)
    #expect(results.count == 2 && results[0])
    service.stop()
}

@Test("複数スレッドからの入力と start/stop が競合してもクラッシュせず、最後は停止状態になる")
func concurrentEventsAndLifecycle() throws {
    let fake = FakeTapBackend()
    let service = EventTapService(backend: fake.backend, requiresAccessibility: false)
    service.updateConfig(HyperConfig(isEnabled: true))
    nonisolated(unsafe) let event = try keyDown(KeyCodeCatalog.a)
    nonisolated(unsafe) let trigger = try keyDown(KeyCodeCatalog.f20)
    let group = DispatchGroup()
    for index in 0..<4 {
        group.enter()
        Thread.detachNewThread {
            for _ in 0..<500 {
                _ = service.handleCGEvent(type: .keyDown, event: index.isMultiple(of: 2) ? event : trigger)
                _ = service.handleCGEvent(type: .tapDisabledByTimeout, event: event)
                _ = service.isListening
            }
            group.leave()
        }
    }
    var threads: [Thread] = []
    for _ in 0..<40 {
        _ = service.start()
        if let thread = service.tapThreadForTesting { threads.append(thread) }
        service.stop()
    }
    #expect(group.wait(timeout: .now() + 10) == .success)
    #expect(!service.isListening && service.tapThreadForTesting == nil)
    #expect(waitUntil { threads.allSatisfy(\.isFinished) })
}
