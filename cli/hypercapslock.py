#!/usr/bin/env python3
"""HyperCapsLock CLI — shares hypercapslock_core with any future front-end.
Usage: python3 cli/hypercapslock.py <command> [--json] [--dry-run] [--yes]
Exit codes: 0 ok / 1 input / 2 app failure / 3 permission / 4 not found."""
import argparse, json, sys, uuid
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import hypercapslock_core as core

def wrap(ok, data=None, error=None):
    if ok: return {"ok": True, "data": data, "meta": {"schema_version": core.SCHEMA_VERSION, "request_id": uuid.uuid4().hex[:12]}}
    return {"ok": False, "error": error}

def emit(args, payload, human):
    if getattr(args, "json", False): print(json.dumps(payload, ensure_ascii=False, indent=2))
    elif not payload.get("ok"): print(f"error: {payload['error']['message']}", file=sys.stderr)
    else: print(human)

ACTION_TEXT = {
    "create": "新規配置", "update": "管理中の設定を更新", "keep": "同じ内容を維持",
    "backup_and_replace": "元のファイルをバックアップして置換",
    "needs_replace_confirmation": "未管理の設定を保持。置換する場合は --replace-existing を付けて再確認",
    "preserve_modified": "導入後の編集を保持。解除時は --keep-edits で編集版を退避できます",
    "save_edits_and_restore": "編集版を退避し、導入前のファイルを復元",
    "save_edits_and_remove": "編集版を退避し、CLIが配置したコピーを削除",
    "preserve_edit_conflict": "退避先の内容や種類が異なるため保持。表示されたパスを確認",
    "preserve_linked": "シンボリックリンクまたはジャンクションを保持",
    "preserve_unsupported": "通常ファイル以外のパスを保持",
    "preserve_backup_conflict": "元のバックアップを確認できません。バックアップの場所と内容を確認",
    "keep_unmanaged": "管理記録のないファイルを保持", "absent": "対象なし",
    "restore_original": "導入前のファイルを復元", "already_restored": "復元済みの元ファイルを保持",
    "remove_managed": "CLIが配置したファイルを削除",
}


def describe_plan(data):
    entries = data.get("actions", data.get("targets", []))
    if data.get("idempotent_replay"):
        heading = "同じ要求の導入結果を確認"
    elif data["dry_run"]:
        heading = "変更計画"
    elif data["can_apply"]:
        heading = "処理結果"
    else:
        heading = "変更を保留"
    lines = [f"{heading} ({data['platform']})"]
    for item in entries:
        lines.append(f"{ACTION_TEXT[item['action']]}　{item['target']}")
        if item.get("saved_edits"):
            lines.append(f"  編集版の退避先　{item['saved_edits']}")
        if item.get("backup"):
            lines.append(f"  バックアップ　{item['backup']}")
        if item.get("current_sha256") and not item["matches_source"]:
            lines.append(f"  現在のSHA-256　{item['current_sha256']}")
        if "actions" in data:
            lines.append(f"  配布元　{item['source']}　SHA-256 {item['sha256']}")
    if not data["can_apply"]:
        lines.append("競合があるため、全ファイルの変更を保留します。")
    return "\n".join(lines)


def describe_restoration(entry):
    recovery = entry["restoration"]
    statuses = {"remove_managed": "解除時に管理コピーを削除", "from_backup": "バックアップから復元可能",
                "original_in_place": "導入先に原本を確認・管理を終了可能",
                "backup_unavailable": "バックアップが欠落または不一致・原本の復旧が必要",
                "unsafe_target": "リンクまたは特殊ファイルのため保留", "unmanaged": "管理外"}
    text = statuses[recovery["state"]]
    if recovery.get("backup"):
        text += f"　バックアップ先 {recovery['backup']}"
    return text


def describe_verification(data):
    repo = "合格" if data["repository_ok"] else "要確認"
    lines = [f"配布元の静的検査　{repo}"]
    lines.extend(f"  要確認　{c['name']}" for c in data["checks"] if not c["ok"])
    for entry in data["deployment"]:
        result = "未導入（検査対象外）"
        if entry["required"]:
            result = "配布元と一致" if entry["matches_source"] else f"要確認 ({entry['state']})"
        lines.append(f"導入先　{result}　{entry['target']}")
        if entry["managed"]:
            lines.append("  復元　" + describe_restoration(entry))
    lines.append("エンジンの稼働・ルールの有効化・権限・実機の入力は未確認です。")
    return "\n".join(lines)


def main(argv=None):
    p=argparse.ArgumentParser(prog="hypercapslock", description="HyperCapsLock — CapsLockをAI開発のコックピットにする (agent CLI)")
    sub=p.add_subparsers(dest="cmd", required=True)
    def common(sp):
        sp.add_argument("--json", action="store_true"); sp.add_argument("--dry-run", action="store_true")
        sp.add_argument("--yes", action="store_true"); sp.add_argument("--idempotency-key")
        sp.add_argument("--timeout", type=float)
    for name in ["status","history","doctor","verify","export"]:
        sp=sub.add_parser(name, help=f"{name} — see docs/AGENT_GUIDE.md"); common(sp)
    sub.choices["history"].add_argument("--limit", type=int, default=20)
    for name in ["doctor", "verify"]:
        sub.choices[name].add_argument("--platform", choices=["mac","windows"])
    sp=sub.add_parser("list", help="list bindings"); common(sp); sp.add_argument("--phase", choices=["core","starter","phase2","excluded"])
    sp=sub.add_parser("get", help="get one binding"); common(sp); sp.add_argument("id")
    for name in ["install","uninstall"]:
        sp=sub.add_parser(name, help=f"{name} platform config"); common(sp); sp.add_argument("--platform", required=True, choices=["mac","windows"])
    sub.choices["install"].add_argument("--replace-existing", action="store_true",
                                       help="未管理の既存ファイルをバックアップして置換する")
    sub.choices["uninstall"].add_argument("--keep-edits", action="store_true",
                                         help="編集版を別ファイルに退避してから、復元または解除する")
    args=p.parse_args(argv)
    try:
        if args.cmd=="status":
            data = core.status()
            lines = [f"hyper-capslock v{core.APP_VERSION} level L{core.AGENT_LEVEL} bindings={data['bindings_count']}"]
            for files in data["installed"].values():
                for entry in files:
                    if entry["managed"]:
                        lines.append(f"{entry['target']}　{describe_restoration(entry)}")
            human = "\n".join(lines)
        elif args.cmd=="list": data={"bindings":core.list_bindings(args.phase)}; human="\n".join(f"{b['id']}\t{b['key']}\t{b['label']}" for b in data["bindings"])
        elif args.cmd=="get": data=core.get_binding(args.id); human=f"{data['id']}: {data['key']} -> {data['label']}"
        elif args.cmd=="history": data={"history":core.history(args.limit)}; human="\n".join(f"{h['at']} {h['event']}" for h in data["history"]) or "(no history)"
        elif args.cmd=="doctor":
            data = core.doctor(args.platform)
            lines = ["配布・導入ファイル　" + ("一致" if data["config_files_ready"] else "要確認")]
            for files in data["deployment"].values():
                for entry in files:
                    lines.append(f"  {entry['state']}　{entry['target']}")
                    if entry["managed"]:
                        lines.append("  復元　" + describe_restoration(entry))
            lines.extend(f"{issue['target']}　{issue['fix']}" for issue in data["issues"])
            human = "\n".join(lines)
        elif args.cmd=="verify":
            data=core.verify(args.platform); human=describe_verification(data)
            if not data["ok"]: emit(args, wrap(False, error={"code":"verify_failed","message":human,"retryable":False,"details":data}), human); return 2
        elif args.cmd=="export": data=core.export(); human=f"files={len(data['files'])} bindings={len(data['bindings'])}"
        elif args.cmd=="install":
            data = core.install(args.platform, dry_run=args.dry_run, idempotency_key=args.idempotency_key,
                                replace_existing=args.replace_existing)
            human = describe_plan(data)
        elif args.cmd=="uninstall":
            if not args.dry_run and not args.yes:
                emit(args, wrap(False, error={"code":"confirmation_required","message":"uninstall requires --yes (or --dry-run)","retryable":False}), ""); return 1
            data=core.uninstall(args.platform, dry_run=args.dry_run, keep_edits=args.keep_edits); human=describe_plan(data)
        emit(args, wrap(True, data=data), human); return 0
    except core.CoreError as e:
        error = {"code": e.code, "message": e.message, "retryable": e.retryable}
        if e.details:
            error["details"] = e.details
            if not args.json:
                error["message"] += "\n" + describe_plan(e.details)
        emit(args, wrap(False, error=error), "")
        return e.exit_code
    except Exception as e:
        emit(args, wrap(False, error={"code":"internal","message":str(e),"retryable":False}), ""); return 2

if __name__ == "__main__":
    # Pipes and redirected files carry UTF-8, independent of the Windows ANSI code page.
    for stream in (sys.stdout, sys.stderr):
        if not stream.isatty():
            stream.reconfigure(encoding="utf-8")
    sys.exit(main())
