# Windows で使う

Cursor のチャットとパネルを使う人には **AutoHotkey v2** を推奨します。アプリの切り替え・ウィンドウ配置だけなら **Kanata** も選べます。起動するのは一方式だけです。どちらも最初の Esc 確認にタスクバーの変更や管理者権限は必要ありません。

## AutoHotkey v2 を入れる

1. Kanata が動いている場合はトレイから終了します。
2. [AutoHotkey v2](https://www.autohotkey.com/) をインストールし、[HyperCapsLock.ahk](https://raw.githubusercontent.com/TaigaShinohara/hyper-capslock/main/windows/autohotkey/HyperCapsLock.ahk) を保存します。ブラウザで本文が開いた場合はファイルとして保存します。末尾が `.ahk` になるようにしてください。
3. 保存したファイルをダブルクリックし、トレイに AutoHotkey のアイコンが出たら、下の「Esc を試す」に進みます。

## Kanata を入れる

1. AutoHotkey の HyperCapsLock スクリプトが動いている場合はトレイの「Exit」で終了します。
2. Windows の「設定」→「システム」→「バージョン情報」の「システムの種類」を確認します。Intel／AMD の x64 なら [x64 zip](https://github.com/jtroo/kanata/releases/download/v1.12.0/windows-binaries-x64.zip)、ARM64 なら [arm64 zip](https://github.com/jtroo/kanata/releases/download/v1.12.0/windows-binaries-arm64.zip) を展開します。この手順は [Kanata v1.12.0](https://github.com/jtroo/kanata/releases/tag/v1.12.0) 用です。
3. ユーザーフォルダの下に `Hyper CapsLock` というフォルダを作ります。zip の中の `kanata_windows_gui_winIOv2_x64.exe`（ARM64 なら `kanata_windows_gui_winIOv2_arm64.exe`）をその中にコピーし、`kanata.exe` に名前を変えます。この版はドライバの追加が不要です。[hyper-capslock.kbd](https://raw.githubusercontent.com/TaigaShinohara/hyper-capslock/main/windows/kanata/hyper-capslock.kbd) も同じフォルダに保存します。
4. **コマンドプロンプト**を開き、次の行で設定を確認します。

```bat
start "" /wait "%USERPROFILE%\Hyper CapsLock\kanata.exe" --cfg "%USERPROFILE%\Hyper CapsLock\hyper-capslock.kbd" --check
echo %ERRORLEVEL%
```

表示された終了コードが `0` なら次の行で起動します。他の場所に保存した場合は、両方のパスを保存先に置き換えます。

```bat
"%USERPROFILE%\Hyper CapsLock\kanata.exe" --cfg "%USERPROFILE%\Hyper CapsLock\hyper-capslock.kbd"
```

トレイに Kanata が表示されたら「Esc を試す」に進みます。既定の Kanata では `Hyper+C` と `Hyper+T` はどのアプリでも入力を遮断します。チャットとパネルを使うには Kanata を終了して AutoHotkey 版に切り替えてください。以前の設定を使っている人は、新しいファイルに切り替えて再起動するまで旧設定が動作します。

## Esc を試す

1. メモ帳で「ファイル」メニューを**マウスで**開き、`CapsLock` を短く押して離します。メニューが閉じたら Esc が届いています。文字入力、Cursor、タスクバーのピンは不要です。
2. `CapsLock` を1秒押して離します。Office やスタートメニューが開かないことを確認します。期待どおりに動かない場合はトレイから終了し、下の「うまくいかないとき」を確認します。

## ショートカットを使う

- `Hyper` は `CapsLock` を押したままにする操作です。`Hyper+Q/W` は前面のウィンドウを左半分・右半分に配置します。
- `Hyper+1/2/3` を使う場合だけ、タスクバーの左から Cursor、プレビュー用ブラウザ、ターミナルの順にピンします。既存の順序を使う場合は、その位置のアプリが開きます。[Windows のキーボードショートカット](https://support.microsoft.com/en-us/accessibility/windows/keyboard-shortcuts-in-windows)
- AutoHotkey 版では、Cursor が前面のとき `Hyper+C` でチャットを開閉します。他のアプリではタスクバーの1番へ移動するので、1番を Cursor にした場合は移動後にもう一度押します。`Hyper+T` は Cursor または VS Code が前面のときだけ下のパネルを開閉します。
- 矢印や行頭・行末を追加する場合は、Kanata ではファイル末尾のコメントに従い対象の `XX` を変更して再起動します。AutoHotkey では `Phase2 := true` に変更し、使いたい割り当てを残してスクリプトを再読み込みします。[割り当て表](../docs/keymap.md)

## ログイン時に起動する・外す

Esc の確認後、自動起動が必要な場合は `Win+R` で `shell:startup` を開き、ショートカットを置きます。

- AutoHotkey は保存した `HyperCapsLock.ahk` へのショートカットを置きます。
- Kanata はフォルダ内を右クリックし「新規作成」→「ショートカット」を選び、「項目の場所」に実際のフルパスを含む起動コマンドを入力します。下の行をコマンドプロンプトで実行して表示された1行を、`--cfg` と引用符を含めてコピーしてください。作ったショートカットを試すときは、先にトレイから Kanata を終了します。

```bat
echo "%USERPROFILE%\Hyper CapsLock\kanata.exe" --cfg "%USERPROFILE%\Hyper CapsLock\hyper-capslock.kbd"
```

停止はトレイの「Exit」または「終了」です。自動起動も外す場合は、作成したショートカットをスタートアップから取り除きます。トレイのアイコンが消えた後、通常の CapsLock が戻ったことを確認します。

## うまくいかないとき

- 大文字固定になる場合は、トレイに使う方式だけが起動しているか確認します。JIS 配列では、IME が CapsLock の押下・解放をツールへ渡さない場合があります。[Windows・JIS の確認手順](../docs/TESTING.md#5-windowsjis-配列)で確かめ、解放が見えない場合は終了します。[AutoHotkey 公式のキー一覧](https://www.autohotkey.com/docs/v2/KeyList.htm)
- AutoHotkey は認識できる名前の Kanata がすでに動いていると起動を取りやめます。それ以外の名前や、あとから起動した Kanata は検出できないため、トレイでも確認してください。
- Office が開く場合は、ほかのキー変換ツールも確認します。レジストリを使う方法は別ツールとの競合時の任意手順です。[Office キーを自分で止める](../docs/windows-office-key.md)
- 管理者権限のウィンドウでは入力が届かない場合があります。通常のメモ帳で動作するか確認してください。AutoHotkey の「Run with UI access」の説明は [公式 FAQ](https://www.autohotkey.com/docs/v2/FAQ.htm) にあります。

Windows 実機での押下と IME の挙動は未確認です。[実機で確認する手順](../docs/TESTING.md)
