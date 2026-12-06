import Foundation

/// `--restore-only`: 画面を出さず、残った CapsLock の割り当てだけを戻す。
public enum RestoreOnlyCommand {
    public static let argument = "--restore-only"

    /// 終了コード: 0 = 復元済みまたは復元不要、1 = 復元できなかった、2 = 別の Hyper CapsLock が使用中。
    public static func run(plan: HidutilPlan, report: (String) -> Void) -> Int32 {
        do {
            switch try plan.recoverAbandoned() {
            case .nothingPending:
                report("復元する割り当ては残っていません。")
                return 0
            case .restored:
                report("CapsLock の割り当てを元に戻しました。")
                return 0
            case .ownedByAnotherProcess:
                report("別の Hyper CapsLock が起動中です。メニューバーから停止または終了してください。")
                return 2
            }
        } catch {
            let detail = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            report("割り当てを復元できませんでした。\(detail) 復元記録は保持しています。Mac を再起動すると解除されます。")
            return 1
        }
    }
}
