# Office キーを自分で止める（任意）

HyperCapsLock の Windows 版は Office キーを送信しません。別のツールの4修飾キーで Office が開くときは、まずそのツールの割り当てを確認してください。ここで扱う変更は、現在の Windows ユーザーの Office 起動コマンドに作用します。[Microsoft の Office キー解説](https://support.microsoft.com/en-us/office/using-the-office-key)・[回避策の出典（Microsoft Q&A）](https://learn.microsoft.com/en-us/answers/questions/4331341/disabling-the-office-hotkey-in-windows-10)

## 停止と復元

1. [OfficeKey.ps1](../windows/office-key/OfficeKey.ps1) を保存し、そのフォルダで Windows PowerShell を開きます。管理者権限は不要です。下の操作は手動で実行します。
2. `.\OfficeKey.ps1 -Action Disable` を実行します。スクリプトは `HKCU\Software\Classes\ms-officeapp\Shell\Open\Command` の元の既定値を、種類と内容、値やキーが存在したかの情報とともに `%LOCALAPPDATA%\HyperCapsLock-OfficeKey-before.clixml` に保存します。その後、既定値だけを変更します。バックアップは復元が終わるまで保持してください。
3. 戻すときは同じ Windows ユーザーで `.\OfficeKey.ps1 -Action Restore` を実行します。元の既定値があれば種類ごと戻し、元が未設定なら既定値を取り除きます。新しく作ったキーは空のものだけを片付けます。既存の名前付き値やサブキーは保持されます。

再度の Disable は保存済みのバックアップがあると停止します。変更後に別のツールが既定値を書き換えていた場合、Restore は現在の値とバックアップを保持してその場所を表示します。レジストリエディターで両者を確認してください。

以前の手順で変更済みの場合、このスクリプトで変更前の値は特定できません。当時のエクスポートを参照して当該キーの既定値だけを戻してください。当時の値が不明な場合は、キーや値を削除せず、関連付けを設定したアプリ側で確認します。


## PowerShell が実行を拒んだ場合

`Get-ExecutionPolicy -List` で適用中のポリシーを確認します。組織のポリシーが適用されていれば管理者に確認するか、この任意手順を見送れます。HyperCapsLock の通常の導入と利用はそのまま進められます。

`RemoteSigned` でダウンロードしたファイルだけがブロックされた場合は、保存した `OfficeKey.ps1` の提供元と中身を確認してください。確認できたファイルに限り、エクスプローラーのプロパティ →「許可する」でブロックを解除してから再実行できます。[Microsoft の実行ポリシーの説明](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_execution_policies)
