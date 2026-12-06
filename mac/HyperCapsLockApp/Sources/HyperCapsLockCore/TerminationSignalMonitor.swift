import Darwin
import Dispatch

/// 終了シグナルを `DispatchSourceSignal` で受け、メインキュー上の通常コードとして通知する。
///
/// シグナルハンドラ内では async-signal-unsafe な処理（割り当ての復元、ファイル操作、ロック）を行わない。
/// `signal(_, SIG_IGN)` で既定動作（即時終了）を止め、配送はディスパッチソースに任せる。
/// SIGKILL・クラッシュ・電源断は捕捉できないため、復旧は次回起動時の復元記録に頼る。
@MainActor
public final class TerminationSignalMonitor {
    public typealias Handler = @MainActor (_ signal: Int32, _ isRepeat: Bool) -> Void

    public static let defaultSignals: [Int32] = [SIGTERM, SIGINT, SIGHUP]

    private var sources: [DispatchSourceSignal] = []
    private var previousDispositions: [Int32: sig_t?] = [:]
    private var received = false

    /// - Parameter handler: メインキューで呼ばれる。最初の通知は `isRepeat == false`、以降は `true`。
    public init(signals: [Int32] = TerminationSignalMonitor.defaultSignals, handler: @escaping Handler) {
        for number in signals {
            previousDispositions[number] = signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let isRepeat = self.received
                    self.received = true
                    handler(number, isRepeat)
                }
            }
            source.resume()
            sources.append(source)
        }
    }

    /// 監視を止め、シグナルの処理を元に戻す。
    public func cancel() {
        for source in sources { source.cancel() }
        sources = []
        for (number, previous) in previousDispositions {
            signal(number, previous ?? SIG_DFL)
        }
        previousDispositions = [:]
    }
}
