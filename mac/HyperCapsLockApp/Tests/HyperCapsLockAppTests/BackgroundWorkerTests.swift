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

@MainActor
@Test("重い処理はメインスレッド外で動き、その間もメインは応答し続ける")
func backgroundWorkDoesNotBlockMain() async {
    let worker = BackgroundWorker<Bool>()
    let task = Task { @MainActor in
        await worker.run {
            Thread.sleep(forTimeInterval: 0.4)
            return Thread.isMainThread
        }
    }
    // 処理中にメインのタイマー相当が何度も回る。
    var ticks = 0
    repeat {
        try? await Task.sleep(for: .milliseconds(40))
        ticks += 1
    } while worker.isRunning && ticks < 50
    let ranOnMain = await task.value
    #expect(!ranOnMain)
    #expect(ticks >= 4)
}

@MainActor
@Test("実行中に再度呼ばれても重ねて走らせず、同じ結果を共有する")
func overlappingRequestsShareOneRun() async {
    let worker = BackgroundWorker<Int>()
    let runs = Counter()
    let first = Task { @MainActor in
        await worker.run {
            Thread.sleep(forTimeInterval: 0.2)
            return runs.increment()
        }
    }
    try? await Task.sleep(for: .milliseconds(30))
    #expect(worker.isRunning)
    let second = await worker.run { runs.increment() }
    let firstResult = await first.value
    #expect(runs.count == 1 && firstResult == 1 && second == 1)
    #expect(!worker.isRunning)

    // 終わった後の呼び出しは新しく走る。
    let third = await worker.run { runs.increment() }
    #expect(third == 2)
}
