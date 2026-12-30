import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import HyperCapsLockCore
import IOKit
import IOKit.hidsystem

/// CGEventTap を用いて低レベルでキー入力を受け取り、HyperEngine の判定結果を実行するサービス。
final class EventTapService: @unchecked Sendable {
    private static let syntheticEventTag: Int64 = 0x4859_0000_0000_0000
    private var escapeTestTag = EventTapService.syntheticEventTag

    private let engine = HyperEngine()
    private let lock = NSLock()

    private var configSnapshot = HyperConfig()
    private var frontmostBundleIDSnapshot: String?

    /// タップの生成・有効化の実体。実機のタップなしでスレッド動作を検証できるよう差し替え可能にしている。
    struct TapBackend: @unchecked Sendable {
        var create: (_ refcon: UnsafeMutableRawPointer) -> CFMachPort?
        var enable: (CFMachPort, Bool) -> Void
        var isEnabled: (CFMachPort) -> Bool

        static let system = TapBackend(
            create: { refcon in
                // セッションのタップはアクセシビリティで足りる。HID タップと違い、入力監視は使わない。
                let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
                return CGEvent.tapCreate(
                    tap: .cgSessionEventTap,
                    place: .headInsertEventTap,
                    options: .defaultTap,
                    eventsOfInterest: CGEventMask(mask),
                    callback: { _, type, event, refcon in
                        guard let refcon else { return Unmanaged.passUnretained(event) }
                        let service = Unmanaged<EventTapService>.fromOpaque(refcon).takeUnretainedValue()
                        return service.handleCGEvent(type: type, event: event)
                    },
                    userInfo: refcon
                )
            },
            enable: { CGEvent.tapEnable(tap: $0, enable: $1) },
            isEnabled: { CGEvent.tapIsEnabled(tap: $0) }
        )
    }

    /// タップ専用スレッドと、その RunLoop を止めるための橋渡し。
    private final class TapThread: @unchecked Sendable {
        private let guardLock = NSLock()
        private var runLoop: CFRunLoop?
        let tap: CFMachPort
        let ready = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        var thread: Thread?

        init(tap: CFMachPort) { self.tap = tap }

        func publish(_ loop: CFRunLoop) {
            guardLock.lock()
            runLoop = loop
            guardLock.unlock()
        }

        func stopRunLoop() {
            guardLock.lock()
            let loop = runLoop
            guardLock.unlock()
            if let loop { CFRunLoopStop(loop) }
        }
    }

    private struct TapRuntime {
        let tap: CFMachPort
        let tapThread: TapThread
    }

    private let backend: TapBackend
    private let requiresAccessibility: Bool
    /// `runtime` の読み書き専用。コールバックからは短時間だけ取り、待機中は保持しない。
    private let stateLock = NSLock()
    private var runtime: TapRuntime?
    /// `start()` / `stop()` を直列化する。スレッドの起動・終了待ちの間は保持するが、コールバックは取らない。
    private let lifecycleLock = NSLock()
    private let eventSource = CGEventSource(stateID: .hidSystemState)

    init(backend: TapBackend = .system, requiresAccessibility: Bool = true) {
        self.backend = backend
        self.requiresAccessibility = requiresAccessibility
    }

    var onTriggerPressStarted: (@Sendable () -> Void)?
    var onDecisionFeedback: (@Sendable (Bool, HyperFeedbackEvent?) -> Void)?
    var onActivateApp: (@Sendable (AppTarget, Bool, Bool) -> Void)?
    var onSnapWindow: (@Sendable (WindowSnapSide) -> Void)?
    /// テストで合成キーの送信先を差し替える。未設定なら実際のキーイベントを送る。
    var keyPosterForTesting: (@Sendable (Int, KeyEventKind, HyperModifierFlags, Int64) -> Void)?

    /// アクセシビリティ権限が付与されているか。
    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func updateConfig(_ config: HyperConfig) {
        lock.lock()
        let wasEnabled = configSnapshot.isEnabled
        configSnapshot = config
        var flushActions: [HyperAction] = []
        if wasEnabled && !config.isEnabled {
            flushActions = engine.reset()
        }
        lock.unlock()

        if !flushActions.isEmpty {
            executeActions(flushActions)
        }
    }

    func updateFrontmostBundleIdentifier(_ bundleID: String?) {
        lock.lock()
        frontmostBundleIDSnapshot = bundleID
        lock.unlock()
    }

    func beginEscapeTest() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        escapeTestTag = Self.syntheticEventTag | Int64.random(in: 1...0x0000_FFFF_FFFF_FFFF)
        return escapeTestTag
    }

    private var currentRuntime: TapRuntime? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return runtime
    }

    var isListening: Bool {
        guard let tap = currentRuntime?.tap else { return false }
        return CFMachPortIsValid(tap) && backend.isEnabled(tap)
    }

    /// テスト用: 現在のタップ専用スレッド。
    var tapThreadForTesting: Thread? { currentRuntime?.tapThread.thread }

    /// タップを専用スレッドの RunLoop に載せて開始する。メインスレッドの負荷とは無関係にキーを処理する。
    /// 呼び出し側（メイン）が待つのは、スレッドが RunLoop に入るまでの一瞬だけ。
    @discardableResult
    func start() -> Bool {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        guard currentRuntime == nil else { return true }
        guard !requiresAccessibility || Self.isAccessibilityTrusted(prompt: false) else { return false }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = backend.create(refcon) else { return false }

        let tapThread = TapThread(tap: tap)
        let backend = self.backend
        let thread = Thread {
            let loop = CFRunLoopGetCurrent()!
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tapThread.tap, 0)
            CFRunLoopAddSource(loop, source, .commonModes)
            tapThread.publish(loop)
            // 有効化と起動完了の通知は RunLoop が回り始めてから行う。
            // これで「ready 後なのに CFRunLoopStop が空振りする」状態を作らない。
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) {
                backend.enable(tapThread.tap, true)
                tapThread.ready.signal()
            }
            // stop() が CFRunLoopStop するまで、このスレッドだけでタップのコールバックを処理する。
            CFRunLoopRun()
            CFRunLoopRemoveSource(loop, source, .commonModes)
            tapThread.finished.signal()
        }
        thread.name = "HyperCapsLock.EventTap"
        thread.qualityOfService = .userInteractive
        tapThread.thread = thread
        thread.start()

        guard tapThread.ready.wait(timeout: .now() + 2) == .success else {
            backend.enable(tap, false)
            CFMachPortInvalidate(tap)
            tapThread.stopRunLoop()
            return false
        }

        stateLock.lock()
        runtime = TapRuntime(tap: tap, tapThread: tapThread)
        stateLock.unlock()
        return true
    }

    func stop() {
        lifecycleLock.lock()
        stateLock.lock()
        let current = runtime
        runtime = nil
        stateLock.unlock()

        // 1. 先にタップを止める（以降、新しいキーはコールバックに来ない）。
        // 2. 専用スレッドの RunLoop を止め、実行中のコールバックが終わるまで待つ。
        // 3. その後でエンジンを初期化して押下中の状態を解放する。
        if let current {
            backend.enable(current.tap, false)
            current.tapThread.stopRunLoop()
            _ = current.tapThread.finished.wait(timeout: .now() + 2)
            CFMachPortInvalidate(current.tap)
        }
        lifecycleLock.unlock()

        lock.lock()
        let flushActions = engine.reset()
        lock.unlock()

        if !flushActions.isEmpty {
            executeActions(flushActions)
        }
    }

    // MARK: - Event Handling

    func handleCGEvent(
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let releases = engine.reset()
            lock.unlock()
            executeActions(releases)
            onDecisionFeedback?(false, nil)
            // タップ専用スレッド上で再有効化する。stop() 済み（runtime なし）なら何もしない。
            if let tap = currentRuntime?.tap {
                backend.enable(tap, true)
            }
            return Unmanaged.passUnretained(event)
        }

        let sourceTag = event.getIntegerValueField(.eventSourceUserData)
        if sourceTag >> 48 == Self.syntheticEventTag >> 48 {
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown || type == .keyUp else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let kind: KeyEventKind = (type == .keyDown) ? .keyDown : .keyUp
        let eventTimeMs = Int64(event.timestamp / 1_000_000)

        lock.lock()
        let wasHolding = engine.isHolding
        let input = HyperKeyInput(
            keyCode: keyCode,
            kind: kind,
            isAutorepeat: isAutorepeat,
            timestampMs: eventTimeMs,
            frontmostBundleIdentifier: wasHolding ? frontmostBundleIDSnapshot : nil,
            modifierBits: event.flags.rawValue
        )
        let decision = engine.handle(input, config: configSnapshot)
        let shouldPlayTriggerSound = configSnapshot.companionSoundEnabled && !wasHolding && engine.isHolding
        let outputTag = decision.feedback?.isEscTap == true ? escapeTestTag : Self.syntheticEventTag
        lock.unlock()

        if !decision.actions.isEmpty {
            executeActions(
                decision.actions,
                outputTag: outputTag,
                fromSlotOne: keyCode == KeyCodeCatalog.num1,
                fromChatShortcut: keyCode == KeyCodeCatalog.c
            )
        }

        if shouldPlayTriggerSound { onTriggerPressStarted?() }

        if decision.feedback != nil || decision.shouldConsume {
            onDecisionFeedback?(decision.isHoldingHyper, decision.feedback)
        }

        return decision.shouldConsume ? nil : Unmanaged.passUnretained(event)
    }

    /// アプリ切り替え直後にチャットを開くための合成ショートカット送信。
    func postShortcut(keyCode: Int, modifiers: HyperModifierFlags) {
        postSyntheticKey(keyCode: keyCode, kind: .keyDown, modifiers: modifiers, outputTag: Self.syntheticEventTag)
        postSyntheticKey(keyCode: keyCode, kind: .keyUp, modifiers: modifiers, outputTag: Self.syntheticEventTag)
    }

    private func executeActions(
        _ actions: [HyperAction],
        outputTag: Int64 = EventTapService.syntheticEventTag,
        fromSlotOne: Bool = false,
        fromChatShortcut: Bool = false
    ) {
        for action in actions {
            switch action {
            case let .sendKey(keyCode, kind, modifiers):
                postSyntheticKey(keyCode: keyCode, kind: kind, modifiers: modifiers, outputTag: outputTag)
            case let .activateApp(target):
                onActivateApp?(target, fromSlotOne, fromChatShortcut)
            case let .snapWindow(side):
                onSnapWindow?(side)
            case .toggleCapsLock:
                toggleSystemCapsLock()
            case .blocked:
                break
            }
        }
    }

    private func toggleSystemCapsLock() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return }
        defer { IOServiceClose(connect) }
        var current = false
        guard IOHIDGetModifierLockState(connect, Int32(kIOHIDCapsLockState), &current) == KERN_SUCCESS else { return }
        _ = IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), !current)
    }

    private func postSyntheticKey(
        keyCode: Int,
        kind: KeyEventKind,
        modifiers: HyperModifierFlags,
        outputTag: Int64
    ) {
        if let keyPosterForTesting {
            keyPosterForTesting(keyCode, kind, modifiers, outputTag)
            return
        }
        guard let cgEvent = CGEvent(
            keyboardEventSource: eventSource,
            virtualKey: CGKeyCode(keyCode),
            keyDown: kind == .keyDown
        ) else {
            return
        }

        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }

        cgEvent.flags = flags
        cgEvent.setIntegerValueField(.eventSourceUserData, value: outputTag)
        cgEvent.post(tap: .cghidEventTap)
    }
}
