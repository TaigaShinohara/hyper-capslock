import CoreGraphics
import Foundation
import HyperCapsLockCore
import Testing
@testable import HyperCapsLockApp

private final class PostedKeys: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [(Int, KeyEventKind)] = []

    func append(_ keyCode: Int, _ kind: KeyEventKind) {
        lock.lock()
        keys.append((keyCode, kind))
        lock.unlock()
    }

    var snapshot: [(Int, KeyEventKind)] {
        lock.lock()
        defer { lock.unlock() }
        return keys
    }
}

private func makeKey(_ keyCode: Int, down: Bool) throws -> CGEvent {
    try #require(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: down))
}

private func enabledService(mode: HyperTriggerMode = .capsLock) -> (EventTapService, PostedKeys) {
    let service = EventTapService()
    let posted = PostedKeys()
    service.keyPosterForTesting = { keyCode, kind, _, _ in
        posted.append(keyCode, kind)
    }
    var config = HyperConfig(isEnabled: true, onboardingStep: .completed, triggerMode: mode)
    config.tapThresholdMs = 250
    service.updateConfig(config)
    return (service, posted)
}

@Test(arguments: [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput])
func interruptionReleasesHyperWithoutAKeyUp(_ reason: CGEventType) throws {
    let service = EventTapService()
    service.updateConfig(HyperConfig(isEnabled: true))
    let trigger = try makeKey(KeyCodeCatalog.f20, down: true)
    let letter = try makeKey(KeyCodeCatalog.a, down: true)
    #expect(service.handleCGEvent(type: .keyDown, event: trigger) == nil)
    _ = service.handleCGEvent(type: reason, event: trigger)
    #expect(service.handleCGEvent(type: .keyDown, event: letter) != nil)
}

@Test("CapsLock の置き換えキーを短く押して離すと Esc を送る")
func shortReservedKeyPressSendsEscape() throws {
    let (service, posted) = enabledService()
    let down = try makeKey(KeyCodeCatalog.f20, down: true)
    let up = try makeKey(KeyCodeCatalog.f20, down: false)
    down.timestamp = 1_000_000_000
    up.timestamp = 1_050_000_000
    #expect(service.handleCGEvent(type: .keyDown, event: down) == nil)
    #expect(service.handleCGEvent(type: .keyUp, event: up) == nil)
    let keys = posted.snapshot
    #expect(keys.map(\.0) == [KeyCodeCatalog.escape, KeyCodeCatalog.escape])
    #expect(keys.map(\.1) == [.keyDown, .keyUp])
}

@Test("CapsLock の置き換えキーを長く押しても Esc は送らない")
func longReservedKeyPressDoesNotSendEscape() throws {
    let (service, posted) = enabledService()
    let down = try makeKey(KeyCodeCatalog.f20, down: true)
    let up = try makeKey(KeyCodeCatalog.f20, down: false)
    down.timestamp = 1_000_000_000
    up.timestamp = 1_400_000_000
    #expect(service.handleCGEvent(type: .keyDown, event: down) == nil)
    #expect(service.handleCGEvent(type: .keyUp, event: up) == nil)
    #expect(posted.snapshot.isEmpty)
}

@Test("変換中でも通常キーと日本語入力用のキーはそのまま通す")
func ordinaryAndJapaneseKeysPassThrough() throws {
    let (service, posted) = enabledService()
    // 104 は JIS のかなキー。文字キーは入力メソッドへ届く必要がある。
    // 45 は N。日本語入力では文字キーが入力メソッドへ届く必要がある。
    for keyCode in [KeyCodeCatalog.a, 45, 104, KeyCodeCatalog.jisEisuu] {
        let down = try makeKey(keyCode, down: true)
        let up = try makeKey(keyCode, down: false)
        #expect(service.handleCGEvent(type: .keyDown, event: down) != nil)
        #expect(service.handleCGEvent(type: .keyUp, event: up) != nil)
    }
    #expect(posted.snapshot.isEmpty)
}

@Test("JIS 英数を使う設定では英数キーを短く押すと Esc を送る")
func shortEisuuPressSendsEscape() throws {
    let (service, posted) = enabledService(mode: .eisuu)
    let down = try makeKey(KeyCodeCatalog.jisEisuu, down: true)
    let up = try makeKey(KeyCodeCatalog.jisEisuu, down: false)
    down.timestamp = 2_000_000_000
    up.timestamp = 2_040_000_000
    #expect(service.handleCGEvent(type: .keyDown, event: down) == nil)
    #expect(service.handleCGEvent(type: .keyUp, event: up) == nil)
    #expect(posted.snapshot.map(\.0) == [KeyCodeCatalog.escape, KeyCodeCatalog.escape])
}

@Test("許可済みのプロセスでは、実際のキー監視が短押しを Esc にし、長押しと文字キーは Esc にしない")
func liveTapTurnsShortReservedPressIntoEscape() throws {
    // キー監視を作れない環境では、この実機確認だけを飛ばす。判断そのものは上のテストで固定している。
    guard EventTapService.isAccessibilityTrusted() else { return }
    let service = EventTapService()
    let posted = PostedKeys()
    service.keyPosterForTesting = { keyCode, kind, _, _ in
        posted.append(keyCode, kind)
    }
    service.updateConfig(HyperConfig(isEnabled: true, onboardingStep: .completed, triggerMode: .capsLock))
    #expect(service.start())
    defer { service.stop() }

    func post(_ keyCode: Int, down: Bool) throws {
        try makeKey(keyCode, down: down).post(tap: .cghidEventTap)
    }
    func waitForPostedCount(_ count: Int) {
        let deadline = Date().addingTimeInterval(1.5)
        while posted.snapshot.count < count && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    try post(KeyCodeCatalog.f20, down: true)
    Thread.sleep(forTimeInterval: 0.05)
    try post(KeyCodeCatalog.f20, down: false)
    waitForPostedCount(2)
    #expect(posted.snapshot.map(\.0) == [KeyCodeCatalog.escape, KeyCodeCatalog.escape])

    try post(KeyCodeCatalog.f20, down: true)
    Thread.sleep(forTimeInterval: 0.4)
    try post(KeyCodeCatalog.f20, down: false)
    Thread.sleep(forTimeInterval: 0.15)
    #expect(posted.snapshot.count == 2)

    try post(KeyCodeCatalog.a, down: true)
    try post(KeyCodeCatalog.a, down: false)
    Thread.sleep(forTimeInterval: 0.1)
    #expect(posted.snapshot.count == 2)
}

@Test("自分で送ったキーは変換し直さない")
func syntheticEventsPassThrough() throws {
    let (service, posted) = enabledService()
    let event = try makeKey(KeyCodeCatalog.f20, down: true)
    event.setIntegerValueField(.eventSourceUserData, value: 0x4859_0000_0000_0001)
    #expect(service.handleCGEvent(type: .keyDown, event: event) != nil)
    #expect(posted.snapshot.isEmpty)
}
