# AGENT_GUIDE — ハイパーCapsLock

AI エージェント向けの使い方メモ。このファイルが、このツールを機械から使うときの正本である。

## アプリの目的（1行）

CapsLock を単押し=Esc／長押し=Hyper に変え、AIチャット⇄エディタ⇄プレビューの往復を速くするキー配置一式。割り当ての正本は docs/keymap.md（本ガイドの bindings はその機械可読版で、Hyper+Enter/Space/V/R/S の扱いは excluded と割り当て表に記載）。macOS ネイティブアプリ (mac/HyperCapsLockApp) 自体の操作は本CLIの対象外（アプリは人間が画面で使う）。

## 到達レベル

- レベル: **L2（操作可能）** / 読み取り: 可 / 操作: 可（install/uninstall） / 検証: `verify` あり（L3の土台。実機のキー効き確認は人間専用のため L3 到達とは宣言しない）
- スキーマ版数: 1 / アプリ版数: 0.2.0
- 目録: `docs/agent-manifest.json` / 操作カタログ: `docs/AGENT_OPERATIONS.md` / 監査: `docs/AGENT_AUDIT.md`

## コマンド一覧

入口: `python3 cli/hypercapslock.py <command>`（Python 3.10+、標準ライブラリのみ）
共通フラグ: `--json` `--dry-run` `--yes` `--idempotency-key <key>` `--timeout <sec>`（timeout は受理のみ＝同梱処理は即時完了。未対応とは扱わない旨をここに明示）

| コマンド | 種別 | 例 |
|---|---|---|
| `status --json` | 読み取り | 状態・版数・導入状態 |
| `list [--phase starter] --json` | 読み取り | 割り当て一覧（安定ID） |
| `get binding:hyper-c --json` | 読み取り | 1件詳細。無いIDは終了コード4 |
| `history --json` | 読み取り | install/uninstall/verify の履歴 |
| `doctor [--platform mac] --json` | 読み取り | ファイルの有無・配布元との一致・未確認の動作 |
| `verify [--platform mac] --json` | 検証 | 配布物の静的検査と導入先の SHA-256 照合 |
| `export --json` | 読み取り | ファイル目録＋SHA-256 |
| `install --platform mac\|windows [--dry-run] [--replace-existing] [--idempotency-key k]` | 書き込み | 設定ファイルを導入先へコピー |
| `uninstall --platform … --yes [--keep-edits]` | 書き込み（破壊的） | CLI が新規配置したコピーを削除し、置換前の原本があれば復元。`--yes` なしは実行しない |

同じ冪等キーは、対象・設定内容・導入先が一致する要求に再利用できます。対象が異なる場合は `idempotency_conflict`、導入後にファイルが消えた場合や編集された場合は `install_changed` を返します。`--dry-run` は毎回その時点の導入計画を返します。

### 既存設定と編集の扱い

- 未管理の同名ファイルと配布元の内容が異なる場合、計画に `needs_replace_confirmation` が出ます。利用者が置換を選んだときは `install --platform mac --replace-existing --dry-run` で対象とバックアップ先を確認し、同じ引数から `--dry-run` を外して適用します。
- 元の内容は専用ホーム内の `.hypercapslock/backups/` に保存します。`uninstall --platform mac --dry-run` で復元先を確認し、`--yes` で復元します。複数回アップデートしても最初の原本を復元できます。
- 導入後に編集したファイルがあれば、そのプラットフォーム全体の操作を保留します。`uninstall --platform mac --keep-edits --dry-run` で編集版の退避先と原本の復元先を確認します。`--dry-run` を `--yes` に替えると、編集版を `.hypercapslock/saved-edits/` に保存して解除します。元が空なら管理コピーを外します。退避先に別の内容がある場合は全体を保留します。元のバックアップを確認できない場合は、そのパスで元の内容を回復してから再実行します。
- 旧版や手作業で置かれた、管理記録のないコピーは、内容が配布元と同じでも解除時に保持します。リンク・ジャンクションを含む導入先はリンク先に書き込みません。
- JSON の `can_apply` は現時点の計画が適用可能かを示します。実行時に再確認します。中断した導入は同じコマンドで再開でき、解除を選ぶと元の状態に戻せます。

### 検査結果の読み方

`doctor` の `installed` は導入先に通常ファイルが存在すること、`matches_source` は配布元との内容一致を示します。引数なしの `doctor` は導入形跡のあるプラットフォームを調べ、導入前はホストOSを対象にします。対応OS以外では `--platform` で対象を選べます。`config_files_ready` は配布・導入ファイルの一致、`restoration_ready` は管理中の原本を戻せる状態、`ready` は両方を踏まえた結果です。バックアップ欠損・不一致時は `restore_unavailable` で場所と対処を確認できます。元の内容を導入先へ戻した場合、解除はその内容を照合して管理を終了します。`verify --platform mac|windows` は指定した導入先の欠落・不一致で終了コード 2 を返します。引数なしの `verify` は配布元の整合性と導入形跡のある各プラットフォームを検査します。導入形跡のない環境では `deployment_ok` は `null` です。`restoration_ok` は管理ファイルの復元可否です。エンジンの起動、ルールの有効化、OS 権限、物理キー入力は `runtime: unverified` と `not_checked` に表示します。

導入先は環境変数 `HYPERCAPSLOCK_HOME` で差し替え可能（テスト用。未指定時はホームディレクトリ）。

## 典型フロー

### 1. 状態を確認してから使う
```
python3 cli/hypercapslock.py status --json
python3 cli/hypercapslock.py list --phase starter --json
python3 cli/hypercapslock.py doctor --platform mac --json
```
### 2. 変更する（必ずドライラン first）
```
python3 cli/hypercapslock.py install --platform mac --dry-run --json
python3 cli/hypercapslock.py install --platform mac --idempotency-key 2026-11-24-mac-1 --json
python3 cli/hypercapslock.py verify --platform mac --json
```
### 3. 失敗したときに調べる
```
python3 cli/hypercapslock.py history --json
python3 cli/hypercapslock.py doctor --json
```

## 入出力スキーマ

- 成功: `{"ok": true, "data": ..., "meta": {"schema_version": 1, "request_id": "..."}}`
- 失敗: `{"ok": false, "error": {"code": "...", "message": "...", "retryable": false}}`
- 終了コード: 0 成功 / 1 入力誤り / 2 アプリ側失敗 / 3 権限不足 / 4 対象なし
- ID: `binding:<key>` 形式で安定。再読み込みで変わらない。秘密情報は出力しない（そもそも保持しない）。

## エラーコード表

| コード | 意味 | 再試行 | 対処 |
|---|---|---|---|
| `not_found` | 対象が無い (4) | 不可 | `list` でID確認 |
| `invalid_input` | 入力誤り (1) | 不可 | 引数を直す |
| `confirmation_required` | `--yes` なしの破壊的操作 (1) | 不可 | `--dry-run` で確認後に `--yes` |
| `config_missing` | 設定ファイル欠落 (2) | 不可 | リポジトリから復元 |
| `verify_failed` | 配布元または導入先の検証不合格 (2) | 修正後 | details の checks と deployment を確認 |
| `install_conflict` / `uninstall_conflict` | 対象ファイルを保護して処理を保留 (2) | 解決後 | details の action とバックアップ先を確認 |
| `invalid_state` | 管理記録の破損 (2) | 復旧後 | 記録とバックアップを保全して確認 |
| `unsafe_path` | 管理用のパスがリンクまたは通常ファイル以外 (2) | 解決後 | 表示されたパスを確認 |

## MCP / SDK

- **MCP: 未対応。CLI を使うこと。** L2/L3 が安定した後の最終段階で、CLIコマンドを同名ツール化する設計のみ将来候補（今回は作らない）。
- **SDK: 未対応。JSON スキーマと CLI を使うこと。** 需要（他アプリからの芯の再利用等）が出たら主言語1つで別作業とする。

## 人間専用操作

| 操作 | 理由 | 人間が行う手順 |
|---|---|---|
| OS権限の許可 (os-permission-grant) | OSの権限ダイアログ（Karabinerのドライバ拡張・入力監視、WindowsのUAC/ドライバ）は本人操作が必須 (C) | mac/README.md・windows/README.md の手順でシステム設定から許可 |
| 物理キーの実押し確認 (physical-key-test) | 物理キー入力と体感（効き・押し心地）の判定は人間のみ (C) | 導入後、実際に CapsLock を単押し/長押しして確認 |
| Raycastホットキー登録 | 登録UIの Record Hotkey は画面操作が前提 (B: 案内まで機械) | mac/raycast/README.md の割当表どおりに記録 |

## やってはいけない操作

- 実ホームへ向けた `uninstall` を `--dry-run` なし・確認なしで実行しない。
- `HYPERCAPSLOCK_HOME` を本番ホームに向けてテストを流さない（テストは temp を使う）。
- プラットフォーム設定ファイル（Karabiner/Kanata/AHK）を bindings.json と無関係に書き換えない。割り当ての正本は `config/bindings.json`。
