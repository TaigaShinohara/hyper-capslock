import Foundation
import Testing
@testable import HyperCapsLockApp

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// 待ち時間ではなく、処理の開始と解放で順序を固定する。
private final class Gate: @unchecked Sendable {
    private let started = DispatchSemaphore(value: 0)
    private let release = DispatchSemaphore(value: 0)

    func markStartedAndWait() {
        started.signal()
        release.wait()
    }

    func waitUntilStarted() {
        started.wait()
    }

    func open() {
        release.signal()
    }
}

@MainActor
@Test("重い処理はメインスレッド外で動き、その間もメインは応答し続ける")
func backgroundWorkDoesNotBlockMain() async {
    let worker = BackgroundWorker<Bool>()
    let gate = Gate()
    let task = Task { @MainActor in
        await worker.run {
            gate.markStartedAndWait()
            return Thread.isMainThread
        }
    }
    await Task.detached {
        gate.waitUntilStarted()
    }.value
    #expect(worker.isRunning)
    // 裏の処理が解放待ちのあいだに、メインの仕事が終わる。
    let mainProgressed = await Task { @MainActor in true }.value
    #expect(mainProgressed)
    #expect(worker.isRunning)
    gate.open()
    let ranOnMain = await task.value
    #expect(!ranOnMain)
    #expect(!worker.isRunning)
}

@MainActor
@Test("実行中に再度呼ばれても重ねて走らせず、同じ結果を共有する")
func overlappingRequestsShareOneRun() async {
    let worker = BackgroundWorker<Int>()
    let runs = Counter()
    let gate = Gate()
    let first = Task { @MainActor in
        await worker.run {
            gate.markStartedAndWait()
            return runs.increment()
        }
    }
    await Task.detached {
        gate.waitUntilStarted()
    }.value
    #expect(worker.isRunning)
    let second = Task { @MainActor in
        await worker.run { runs.increment() }
    }
    gate.open()
    let firstResult = await first.value
    let secondResult = await second.value
    #expect(runs.count == 1 && firstResult == 1 && secondResult == 1)
    #expect(!worker.isRunning)

    // 終わった後の呼び出しは新しく走る。
    let third = await worker.run { runs.increment() }
    #expect(third == 2)
}
