# 割り当て表

このファイルが割り当て表の正本。確認の手順は [確認の手順](TESTING.md)。
macOS で迷わないため、まずネイティブアプリでキーと変更内容を選び、権限を許可してから Esc を試す。Karabiner、WindowsのKanata・AutoHotkeyは代替導線。

Macの内蔵JISで確認した操作と、Windowsでの検証範囲は[確認記録](TESTING.md#実機とciの確認記録)にまとめた。

## 往復

`Hyper+1` エディタ → `Hyper+C` チャット → `Enter` で送る → `Hyper+2` プレビュー（または `Hyper+T` パネル）→ `Hyper+1` エディタ

`Hyper+C` と `Hyper+T` は開閉である。開いていると閉じる。

## macOS ネイティブアプリの初期設定

初回は停止中です。有効化すると、選んだ CapsLock または JIS 英数キーが短押しで Esc になります。押したままの間はアプリが次のキーを判定します。トリガーを押した時点では4修飾を出力しません。

| 操作 | 初期設定 | 有効にしたとき |
| --- | --- | --- |
| `Hyper+1 / 2 / 3` | オフ | 各スロットで選んだアプリを前面にする |
| `Hyper+C` | オフ | Cursor 前面で ⌘L、それ以外では Cursor を前面にする。数字キーの設定は独立 |
| `Hyper+T` | オフ | Cursor または VS Code 前面で ⌘J |
| `Hyper+Q / W` | オフ | 前面のウィンドウを左右に配置する |
| `Hyper+H / J / K / L / A / E / B / F` | オフ | 矢印、行頭・行末、単語移動 |
| 未割り当てキー | 遮断 | 外部転送をオンにすると、そのキーに ⌘⌃⌥⇧ を付けて送る。ピリオドは常に遮断 |

## Karabiner と Windows の割り当て

| 操作 | 役割 | macOS（Karabiner） | Windows（Kanata） | Windows（AutoHotkey・推奨） |
| --- | --- | --- | --- | --- |
| `CapsLock` をすぐ離す | 入力欄から出る。生成は止まらない | `Esc` | `Esc` | `Esc` |
| `CapsLock` を押したまま | 次のキーの意味を変える | `Command+Control+Option+Shift` を押したままにする | 別の意味の一覧に切り替える。4つの修飾は送らない | 押している印だけを付ける。4つの修飾は送らない |
| `Hyper+C` | チャットを呼ぶ | Cursor が前面なら `Command+L`。違うアプリなら Cursor を前面にするだけで、`Command+L` は送らない | 遮断 | Cursor が前面なら `Ctrl+L`。違うときはタスクバーの1番（`Win+1`） |
| `Hyper+1` | エディタを前面に | `/usr/bin/open -a Cursor` | `Win+1` | `Win+1` |
| `Hyper+2` | プレビューを前面に | `/usr/bin/open -a "Google Chrome"`（例。名前は変える） | `Win+2` | `Win+2` |
| `Hyper+3` | ターミナルアプリを前面に | `/usr/bin/open -a Terminal`（例。名前は変える） | `Win+3` | `Win+3` |
| `Hyper+T` | エディタ下のパネルを開閉 | Cursor か VS Code が前面のときだけ `Command+J`。それ以外は何もしない | 遮断 | Cursor か VS Code が前面のときだけ `Ctrl+J` |
| `Hyper+Q` | ウィンドウを左半分 | 最初は割り当てない。押さない | `Win+←` | `Win+←` |
| `Hyper+W` | ウィンドウを右半分 | 最初は割り当てない。押さない | `Win+→` | `Win+→` |

Windows の `Hyper+1` / `Hyper+2` / `Hyper+3` は、タスクバーの左からその位置にピンしたアプリ。Cursor を1番、プレビュー用のブラウザを2番、ターミナルを3番にピンすると、表どおりに移動する。

> [!WARNING]
> Karabiner では、割り当てるまで Q、W、H を押さない。`Command+Q` は終了、`Command+W` は閉じる、`Command+H` は隠す、という動作をアプリが持つことがある。ほかの修飾が付いていてもそうなるかは未確認。

## 第2弾と、入れないキー

| 操作 | 扱い |
| --- | --- |
| `Hyper+Enter` | Windows は通常・テンキーの Enter をともに遮断。ネイティブ版の既定も遮断。ネイティブ版の外部転送をオンにした場合と Karabiner のコアルールでは4修飾付きで届く。 |
| `Hyper+S` | 無い。スクリーンショットを AI に渡す機能は実装していない。 |
| `Hyper+R` | 無い。 |
| `Hyper+Space` | 無い。ランチャーが入っていないときに別のメニューが開くのを避ける。 |
| `Hyper+V` | 無い。あとから1個足すときの候補（クリップボード履歴）。 |
| `Hyper+H` / `J` / `K` / `L` | 第2弾。矢印。最初は無効。 |
| `Hyper+A` / `E` | 第2弾。行頭 / 行末。最初は無効。 |
| `Hyper+B` / `F` | 第2弾。単語ごと。最初は無効。 |
| `Hyper+ピリオド` | macOS の安全ルールを有効にすると、何も送らない。 |

第2弾の移動は、押している Command／Shift／Control／Option を引き継いで送る。割り当て済みの修飾とは和集合で合成する。例: `Hyper+Shift+L` は `Shift+→`、`Hyper+Shift+A` は `Command+Shift+←`、`Hyper+Shift+B` は `Option+Shift+←`。押している間に Shift を離しても、同じキーのリピートと解放は押した時点の修飾のまま。ネイティブ版だけの動作。実機での入力は未確認。

## OS で違うところ

Karabiner のコアルールの長押しは、`Command+Control+Option+Shift` を本当に押したままにする。割り当てていないキーは、その4つと一緒にアプリへ届く。付属のショートカットは CapsLock／英数トリガーが押されている間だけ動作し、物理4修飾だけの操作は各アプリに届く。

Windows の長押しは修飾キーを押さない。Hyper 中の Enter とテンキー Enter は遮断する。専用の割り当ても遮断設定もないキーは、通常の入力として届く。Office キーにはならない。

Kanata は前面のアプリを見分けないため、C と T の組み合わせは遮断する。チャットとパネルの開閉には AutoHotkey 版を選ぶ。右 Alt だけは、長押しの判定の対象外。

AutoHotkey は Cursor が前面かどうかを見てから送る。Kanata と AutoHotkey は同時に動かさない。

## 公式の資料との対応

ここに書いた「公式ではこうなっている」は、次のページの記述。今の Cursor の版で同じキーが同じ動作かは、実機の確認がまだ。

<details>
<summary>出典を開く</summary>

- Cursor のキーボードショートカット: https://cursor.com/docs/reference/keyboard-shortcuts
  - `Escape` は Unfocus field（入力欄からフォーカスを外す）。
  - 生成の取り消しは `Command+Shift+Backspace`。変更の提案があるときは、同じキーが全部却下。
  - `Command+L` または `Command+K` はサイドパネルの開閉。選択中は、同じページに「新しいチャットへ選択を追加」とも書いてある。
  - `Command+Shift+L` は選択をチャットに追加。これは送らない。
  - 変更の提案があるときの `Command+Enter` は全部承認。これは送らない。
  - チャット欄で打っているときの `Command+Enter` は強制送信。普通の `Enter` はキューへ入れる。
  - 同じページに、Cursor のキーは VS Code のキー割り当てを基準にし、Keyboard Shortcuts で変えられる、とある。
- VS Code の既定キー: https://code.visualstudio.com/docs/reference/default-keybindings
  - `Command+Shift+L` / `Ctrl+Shift+L` は、選択中の文字の出現をすべて選択する。これは送らない。
  - `Command+L` / `Ctrl+L` は現在の行を選択する。チャットを開くキーではない。
  - `Command+Enter` / `Ctrl+Enter` は下に行を挿入する。
- VS Code のパネル: https://code.visualstudio.com/docs/editing/getting-started/tips-and-tricks
  - Toggle Panel は `Command+J` / `Ctrl+J`。開閉なので、開いていると閉じる。
- VS Code のターミナル: https://code.visualstudio.com/docs/terminal/basics/
  - 既定の開閉は `Control+バッククォート`。JIS ではこの文字の位置が違うので、`Hyper+T` はバッククォートを送らない。
- Windows のタスクバー: https://support.microsoft.com/en-us/accessibility/windows/keyboard-shortcuts-in-windows
  - `Win+数字` は、その位置にピンしたアプリを開く。すでに起動していれば、そのアプリに切り替える。
- ウィンドウを半分に: https://learn.microsoft.com/en-us/windows/configuration/keyboard-filter/predefined-key-combinations
  - `Win+←` は左半分、`Win+→` は右半分。
- Office キー: https://support.microsoft.com/en-us/office/using-the-office-key
  - Office キー単体で Office アプリ（無ければ Office.com）。`+W` は Word、`+T` は Teams、`+L` は LinkedIn。ほかに `P` / `X` / `O` / `D` / `N` / `Y`。
  - `Ctrl+Alt+Shift+Win` が Office キーと同じ、という文は Microsoft Q&A の回答にある。製品ページの本文が4つのキーをそのまま列挙しているわけではない。https://learn.microsoft.com/en-us/answers/questions/4331341/disabling-the-office-hotkey-in-windows-10
  - この設定はその4つを送らない。
- macOS の診断収集: https://podcasters.apple.com/assets/Mac-sysdiagnose-logging-instructions.pdf
  - Finder が前面のとき、`Command+Option+Shift+Control+ピリオド` で sysdiagnose が始まる、と Apple の手順にある。macOS の安全ルールは、そのピリオドを捨てる。

</details>
