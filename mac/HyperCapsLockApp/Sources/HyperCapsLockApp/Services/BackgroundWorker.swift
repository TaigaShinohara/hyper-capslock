import Foundation

/// 重い同期処理（IOKit・ファイル・Bundle 読み込みなど）をメインスレッド外で実行し、結果だけを
/// 呼び出し元の MainActor に返す。実行中に再度呼ばれたら重ねて走らせず、実行中の結果を共有する。
@MainActor
final class BackgroundWorker<Outcome: Sendable> {
    private var inFlight: Task<Outcome, Never>?
    private let priority: TaskPriority

    init(priority: TaskPriority = .utility) {
        self.priority = priority
    }

    var isRunning: Bool { inFlight != nil }

    /// `work` はメインスレッド以外で動く。実行中なら新しい `work` は捨て、実行中の結果を待つ。
    func run(_ work: @escaping @Sendable () -> Outcome) async -> Outcome {
        if let inFlight { return await inFlight.value }
        let task = Task.detached(priority: priority) { work() }
        inFlight = task
        let outcome = await task.value
        inFlight = nil
        return outcome
    }
}
