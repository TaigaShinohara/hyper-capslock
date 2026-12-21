import SwiftUI

/// アプリの色は正式アイコンから採る（docs/app-theme.md が正本）。
/// 役割: teal = 主役（操作・実行中）、orange = 注意と相棒の差し色、
/// yellow = キーキャップの強調（CAPS の文字色）、navy / key = キーの地色。
enum AppTheme {
    static let inset: CGFloat = 20
    static let sectionSpacing: CGFloat = 16

    /// アイコンの背景の濃紺
    static let navy = Color(red: 20.0 / 255, green: 30.0 / 255, blue: 68.0 / 255)
    /// キーキャップの黒
    static let key = Color(red: 35.0 / 255, green: 35.0 / 255, blue: 41.0 / 255)
    /// 計器盤のティール。ボタン・スイッチの tint やアイコン強調に使う
    static let teal = Color(red: 10.0 / 255, green: 128.0 / 255, blue: 122.0 / 255)
    /// 成功の表示は明暗に合わせてアイコンの色を使い分ける。
    static let tealText = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            return NSColor(srgbRed: 46.0 / 255, green: 230.0 / 255, blue: 184.0 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 7.0 / 255, green: 110.0 / 255, blue: 104.0 / 255, alpha: 1)
    })
    /// ヘッドセットと計器のオレンジ
    static let orange = Color(red: 245.0 / 255, green: 125.0 / 255, blue: 30.0 / 255)
    /// CAPS の黄色
    static let yellow = Color(red: 255.0 / 255, green: 214.0 / 255, blue: 10.0 / 255)
    /// コックピット窓の淡色
    static let pale = Color(red: 217.0 / 255, green: 236.0 / 255, blue: 235.0 / 255)
}

/// アイコンのキーキャップを模した小さなマーク。ヘッダーで使う。
struct KeyMarkView: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26)
                .fill(AppTheme.key)
            RoundedRectangle(cornerRadius: size * 0.26)
                .strokeBorder(AppTheme.navy.opacity(0.6), lineWidth: 1)
            Text("⇪")
                .font(.system(size: size * 0.52, weight: .bold))
                .foregroundStyle(AppTheme.yellow)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
