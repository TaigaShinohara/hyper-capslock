import Foundation

/// スリープやユーザー切り替えのあと、キー変換を再開するときの判断。
public enum WakeResumePolicy {
    /// Bluetooth / USB キーボードの再接続を待ちながら試す間隔。
    public static let retryDelaysMs: [UInt64] = [400, 1000, 1500, 2500, 3000]

    public static let failureIssueID = "wake-resume"
    public static let failureTitle = "スリープのあとキー変換を再開できませんでした"
    public static let failureDetail = "キーボードの接続とアクセシビリティの許可を確認して、もう一度有効にしてください。"

    /// 許可があり、開始を妨げる理由がなければ再開してよい。
    public static func canAttemptResume(accessibilityTrusted: Bool, startObstacle: String?) -> Bool {
        accessibilityTrusted && startObstacle == nil
    }
}
