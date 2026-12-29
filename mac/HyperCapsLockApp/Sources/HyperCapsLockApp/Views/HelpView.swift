import SwiftUI

struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Hyper CapsLock の使い方")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("選んだキーを短く押すと Esc になります。押し続けているあいだは、チャットやエディタへ移るショートカットになります。")
                    .fixedSize(horizontal: false, vertical: true)

                helpRow("1", "使うキーを選ぶ。CapsLock か、JIS キーボードの英数です。")
                helpRow("2", "アクセシビリティを許可する。システム設定がパスワードを求めたら、この Mac のログインパスワードを入れます。")
                helpRow("3", "アプリに戻り、「有効にして試す」を押す。選んだキーを短く押して Esc を確認します。")
                helpRow("4", "止める・終了するときは、メニューバーの「一時停止」か「停止して終了」を使います。")

                Text("開けないとき")
                    .font(.headline)
                Text("ダウンロードしたアプリが「開けません」と出る場合は、開発元を確認できていない状態です。自分でビルドしたアプリは、リポジトリの手順で作り直して開いてください。配布用に署名と公証をする手順は、macOS の手順書にあります。")
                    .fixedSize(horizontal: false, vertical: true)

                Text("このアプリが使う許可はアクセシビリティです。入力監視は、このアプリのキー変換には使いません。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 460, height: 420)
        .tint(AppTheme.teal)
    }

    private func helpRow(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.headline)
                .frame(width: 18, alignment: .leading)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ConfigRecoveryView: View {
    var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            KeyMarkView()
            Text("設定を読み込めませんでした")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text("保存されていた設定が壊れているため、前回の内容は使っていません。壊れたデータはそのまま残しています。初期設定に戻すと、キーの選択からやり直せます。")
                .fixedSize(horizontal: false, vertical: true)
            Button("初期設定に戻す", action: appState.resetUnreadableConfig)
                .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding(AppTheme.inset)
        .frame(width: 540, height: 600, alignment: .topLeading)
        .tint(AppTheme.teal)
    }
}
