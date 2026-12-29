# macOS

## ネイティブアプリ

macOS 14 以降と、Swift 6 以降を含む Xcode または Command Line Tools が必要です。ターミナルでリポジトリを取得し、アプリをビルドします。取得済みの場合はリポジトリのルートから3行目を実行してください。

```bash
git clone https://github.com/TaigaShinohara/hyper-capslock.git
cd hyper-capslock
./mac/HyperCapsLockApp/scripts/build_app.sh
```

生成先は `mac/HyperCapsLockApp/dist/Hyper CapsLock.app` です。Finder でこのアプリを「アプリケーション」にコピーし、コピー先から開いてください。アクセシビリティの許可とログイン時起動は、このコピーを使って設定します。

1. アプリを開き、使うキーを選ぶ。CapsLock を選んだら、対象キーボードと予約する F19 または F20 を確認する。JIS の「英数」だけを選ぶと、CapsLock の設定を維持できる。短押しは Esc になり、英数キー本来の入力切替は置き換わる。
2. VoiceOver を Caps Lock で操作している場合は、JIS 英数か「有効にせず設定を開く」を選ぶ。「相棒の声」は初回はオフ。必要なら設定の「詳細設定」で試聴してオンにする。
3. アクセシビリティを許可し、アプリに戻って「有効にして試す」。ガイドを前面にして選んだキーを短く押す。「長押し」と表示されたら、その場で単押しと判定する時間を延ばして試せる。
4. Esc を確認したら「完了」で使い始められる。数字キーを試す場合は「その他」から「数字キーを試す」を選び、実在するアプリを指定して「往復を試す」を押す。トリガーキー＋1 で選んだアプリへ移動し、キーを離して同じ操作でガイドに戻る。「数字キーを有効にして完了」を選ぶと、以後は 1・2・3 が各番号のアプリに切り替える。「参照…」で外付けドライブなどのアプリも選べる。
5. 停止や終了はメニューバーから行う。ユーザーを切り替えたときやスリープ時も停止する。メニューで停止理由を確認し、再開できる。再起動後は設定を確認して有効にする。

### すでにキーを割り当てている場合

- **CapsLock が競合する**場合は、表示された割り当てを残したまま別のキーボードや「英数」を選べる。自動確認は macOS の修飾キー設定と読み取れる HID マッピングが対象。Karabiner、Raycast、キーボード本体での割り当ては、それぞれの設定を確認する。
- **F19／F20 を使っている**場合は、使っていない方を予約する。予約中はそのキーを CapsLock 経由の入力と同じように扱う。F18 と予約していない方のキーは通常どおり使える。両方使う場合は英数または停止を選ぶ。
- **既存の Hyper ショートカットを使う**場合は、競合する機能を設定でオフにする。「未割り当てキーを他アプリへ渡す」をオンにすると、未割り当ての組み合わせを Command＋Control＋Option＋Shift 付きで送る。有効なアプリ内割り当てが先に処理され、ピリオドは遮断される。
- **移動キーに物理修飾を足せる**。第2弾の H/J/K/L/A/E/B/F と Hyper+C/T は、押している Command／Shift／Control／Option を割り当て済みの修飾と合成して送る。`Hyper+Shift+L` は `Shift+→`（選択）、`Hyper+Shift+A` は `Command+Shift+←`。CapsLock のロックや Fn は引き継がない。実機での入力は未確認。
- **Cursor／VS Code で独自のショートカットを使う**場合は、C と T を個別にオフにできる。C は Cursor が前面で Command＋L、ほかのアプリが前面なら Cursor へ移動する。1 番のアプリは自由に変更できる。T は Cursor または VS Code が前面で Command＋J を送る。
- **復元に失敗した**場合は、メニューや設定画面で「復元を再試行」する。外部ツールで割り当てを変更する場合は、先にアプリを停止する。macOS のキー割り当てはキーボードごとに配列単位で更新するため、別ツールがまったく同じタイミングで書き込んだ変更までは保護できない。
- **アプリが強制終了した・落ちた**場合、CapsLock → F19／F20 の割り当てが残ることがある。`kill`（SIGTERM）、Ctrl+C（SIGINT）、SIGHUP は通常の終了と同じ経路で割り当てを戻してから終了する。SIGKILL（`kill -9`）、クラッシュ、電源断は捕捉できず、割り当てが残る。復元記録は残るので、次のどれかで戻せる。
  1. アプリを起動し直す。起動時に記録から自動で戻し、戻したことを画面に表示する。ログイン時起動をオンにしていれば、ログイン時にも同じ処理が走る。
  2. アプリを開かずに戻す。`Hyper CapsLock.app/Contents/MacOS/HyperCapsLockApp --restore-only` を実行する。終了コードは 0（復元済み・復元不要）、1（復元できなかった）、2（別の Hyper CapsLock が起動中で、書き込まなかった）。
  3. Mac を再起動する。割り当ては再起動で消える。
  シグナルでの終了時に復元できなかった場合は、確認ダイアログを出さず、復元記録を保持して終了する。2 回目のシグナルは即座に終了させる（記録は残る）。常駐の復元プロセス（launchd など）は追加していない。アプリが起動していない間に割り当てが残るのは強制終了の直後だけで、上の手順で戻せるため、常駐を増やす利点より管理の手間と危険のほうが大きいと判断した。
- **旧版の CapsLock → F18 が残っている**場合は、旧版が変更したキーボードを特定できないため、その状態を案内する。元の設定ツールで対象の割り当てを確認するか、再起動後に再確認する。

### セキュア入力と署名

- **パスワード欄などのセキュア入力中**は、macOS がイベントタップへキーを渡さないため、CapsLock は変換されず、予約した F19／F20 がそのままアプリに届く。無害な仕様で、入力を終えれば元に戻る。
- **署名とアクセシビリティの許可**は結びついている。`build_app.sh` は Apple Development 証明書があればそれで署名する。無い場合の ad-hoc 署名は、再ビルドのたびに署名IDが変わり、許可が無効になる。そのときは「アクセシビリティ」からアプリを外して追加し直す。証明書があれば、再ビルド後も許可が残る。
- Hardened Runtime を有効にして署名する。公証（notarization）は行わない。配布するときは、持ち主の Mac で次を行う。証明書と Apple Developer Program が必要。このリポジトリの作業では証明書を作らない。
  1. Developer ID Application 証明書で署名する。`codesign --force --deep --options runtime --sign "Developer ID Application: 名前 (TEAMID)" "Hyper CapsLock.app"`
  2. `ditto -c -k --keepParent "Hyper CapsLock.app" HyperCapsLock.zip`
  3. `xcrun notarytool submit HyperCapsLock.zip --keychain-profile "プロファイル名" --wait`
  4. `xcrun stapler staple "Hyper CapsLock.app"`
- 検疫が付いた ad-hoc 署名のアプリは、macOS が「開けません」と止める。自分でビルドしたアプリは、検疫を付けずに開く。配布物は上の署名と公証を済ませてから渡す。
- ネイティブアプリのキー監視はアクセシビリティを使う。入力監視は Karabiner を使う場合の許可で、このアプリの変換には使わない。
- ネイティブアプリの短押し上限の初期値は 250 ミリ秒。変えられる範囲は 120〜1000 ミリ秒。Karabiner と Kanata の確認手順にある 200 ミリ秒は、そちらの設定の値。
- バージョンの正本はリポジトリ直下の `VERSION`。`Info.plist` と CLI の `APP_VERSION` は同じ値にそろえ、`tests/test_cli.py` が一致を確認する。

## 代替: Karabiner-Elements

ネイティブアプリではなく Karabiner-Elements を使う場合だけ、次の手順を使う。Raycast の Hyper Key はオンにしない。公式の説明では、Karabiner などが同じキーを先に取ると Hyper Key は効かない。

https://manual.raycast.com/hyper-key

割り当て表は [割り当て表](../docs/keymap.md)。確認の手順は [確認の手順](../docs/TESTING.md)。

このKarabiner設定での物理キー押下は未確認。

## 1. Karabiner-Elements を入れる

```bash
brew install --cask karabiner-elements
```

または [Karabiner-Elements](https://karabiner-elements.pqrs.org/) から入れる。トリガー押下を判別するため 15.5.19 以降を使用する。[Karabiner の変数式](https://karabiner-elements.pqrs.org/docs/json/complex-modifications-manipulator-definition/to/set-variable/)
初回に「入力監視」と「ドライバ拡張」の許可を求められる。システム設定で許可する。

## 2. ファイルを置いてから、画面で有効にする

これはどちらか一方ではない。公式のファイルの場所にコピーし、そのあと設定画面でルールを「Enable」する。

https://karabiner-elements.pqrs.org/docs/json/location/

リポジトリのフォルダで配置先を確認し、導入します。

```bash
python3 cli/hypercapslock.py install --platform mac --dry-run
python3 cli/hypercapslock.py install --platform mac
```

同名の独自設定がある場合、導入は保留されます。元の内容を保管して入れ替える手順は[既存ファイルの扱い](../docs/AGENT_GUIDE.md)にあります。

Karabiner-Elements の設定を開き、「Complex Modifications」→「Add predefined rule」を開く。
画面の一覧では「Hyper CapsLock — AI開発のコックピット」と表示される。その中から、次の2つだけを「Enable」する。

1. `1. コア`
2. `2. 安全`

`3` 以降は、次の確認が終わるまで「Enable」しない。`5. 第2弾`、`6. 任意・JIS`、`7. 任意` は、自分で足すときまで「Enable」しない。

旧版から更新するときは、以前に有効化した Hyper CapsLock のルールを外し、使うルールを新しいファイルから追加し直す。Karabiner は有効化したルールのコピーを保持するため、ファイルの交換だけでは入力の判定は切り替わらない。

## 3. 最初の成功

Karabiner-EventViewer を開く。

1. `CapsLock` をすぐ離す。`escape` が出る。大文字固定にはならない。
2. `CapsLock` を1秒押したままにする。`left_shift`、`left_command`、`left_control`、`left_option` の4つが同時に押されたままになる。`left_command` だけ、にはならない。

> [!WARNING]
> macOS では、割り当てるまで Q、W、H を押さない。`Command+Q` は終了、`Command+W` は閉じる、`Command+H` は隠す、という動作をアプリが持つことがある。ほかの修飾が付いていてもそうなるかは未確認。

付属ルールは CapsLock／英数の押下中だけ反応する。通常の解放後、物理4修飾と数字だけを押しても Hyper CapsLock のアプリ切替は起きない。押したままキーボードを外した場合は、再接続して同じトリガーを一度押して離す。EventViewer の Variables で `hypercapslock_caps_held` と `hypercapslock_eisuu_held` が両方 0（または未設定）なら元に戻っている。再接続できず 1 が残ったときは、Karabiner を再起動してから既存の4修飾ショートカットを使う。

200ミリ秒より長く押してから離すと、`Esc` にはならない。これは、すぐ離す操作と長押しの境界で、200という数字はこちらの選択。

ここまで期待どおりなら、ルール `3. スターター` と `4. スターター` を「Enable」する。
ルール `4. スターター` のブラウザとターミナルは例なので、JSON の `/usr/bin/open -a` のアプリ名を自分の環境に変えてから、ファイルをコピーし直す。変えたあとは、一度ルールを外して、もう一度「Enable」する。外さずに反映されるかは未確認。

アプリ名が違うと、macOS がエラーを出す。

## 4. あとから1個足す

- 矢印などはルール `5. 第2弾`。1個だけ欲しいときは、そのルールの中の、いらないキーの定義を消してから「Enable」する。JSON に手順のコメントは無い。ルール `7. 任意` を有効にしたままルール `5. 第2弾` も有効にすると、H の扱いが重なる。両方有効なときにどちらが勝つかは未確認なので、第2弾を入れるときはルール `7. 任意` を外す。
- JIS で英数キーが `japanese_eisuu` として出るときだけ、ルール `6. 任意・JIS` を「Enable」する。EventViewer で、押したキーが `caps_lock` か `japanese_eisuu` かを見てから決める。両方「Enable」すると、両方のキーが Hyper になる。
- ウィンドウの左半分と右半分は、最初に入れるキーには含めていない。[Raycast で足す](raycast/README.md)。足すまでは Q と W を押さない。終了が怖いあいだは、ルール `7. 任意` を「Enable」すると Q、W、H を捨てる。そのあいだは Raycast からそのキーは見えない。

## 5. 外し方

1. 「Complex Modifications」の一覧で、入れたルールを外す。
2. リポジトリのフォルダで解除後に戻るファイルを確認し、実行します。

```bash
python3 cli/hypercapslock.py uninstall --platform mac --dry-run
python3 cli/hypercapslock.py uninstall --platform mac --yes
```

配置後に編集していて解除が保留された場合は、両方のコマンドに `--keep-edits` を追加します。編集版を表示された場所に保存し、以前の設定があれば元に戻します。以前に手動でコピーした管理外のファイルはそのまま残ります。

ルールを外すと、`CapsLock` は macOS の元の動作に戻る。
Karabiner-Elements 自体を終了すると、ほかの Karabiner のルールも止まる。Hyper だけをやめるときは、アプリは終了せず、ルールだけを外す。

## うまくいかないとき

- 大文字固定になる: ルール `1. コア` が「Enable」されていない。
- 長押しで Command しか点かない: 古い設定が残っている。この JSON は、4つの修飾を別々のイベントにしていない。EventViewer で4つ同時かを見る。
- チャットが開かない: Cursor の bundle id が違う。EventViewer の Frontmost Application に出る名前を、ルール `3. スターター` の `bundle_identifiers` に入れる。今の値 `com.todesktop.230313mzl4w4u92` は、Cursor のフォーラムで開発元が「変えない」と書いたもの。https://forum.cursor.com/t/cursor-bundle-identifier/779
- 管理者やパスワード欄で効かないことがある。Raycast の Hyper Key とは別問題で、こちらは未確認。
