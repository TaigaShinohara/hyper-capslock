"""Shared core for HyperCapsLock. GUI-less: the CLI (and any future
front-end) must go through this module — no second implementation."""
import hashlib, json, os, shutil, stat, sys, tempfile, uuid
from contextlib import ExitStack, contextmanager, nullcontext
from datetime import datetime, timezone
from pathlib import Path

SCHEMA_VERSION = 1
APP_VERSION = "1.0.0"
AGENT_LEVEL = 2

REPO_ROOT = Path(__file__).resolve().parent.parent
PLATFORM_FILES = {
    "mac": [("mac/karabiner/hyper-capslock.json",
             ".config/karabiner/assets/complex_modifications/hyper-capslock.json")],
    "windows": [("windows/kanata/hyper-capslock.kbd",
                 "hyper-capslock/kanata/hyper-capslock.kbd"),
                ("windows/autohotkey/HyperCapsLock.ahk",
                 "hyper-capslock/autohotkey/HyperCapsLock.ahk")],
}

class CoreError(Exception):
    def __init__(self, code, message, exit_code=2, retryable=False, details=None):
        super().__init__(message); self.code=code; self.message=message
        self.exit_code=exit_code; self.retryable=retryable; self.details=details

def state_home():
    return Path(os.environ.get("HYPERCAPSLOCK_HOME", str(Path.home()))).absolute()

def _now():
    return datetime.now(timezone.utc).isoformat()

def _bindings():
    p = REPO_ROOT/"config"/"bindings.json"
    if not p.exists(): raise CoreError("config_missing","bindings.json not found",2)
    return json.loads(p.read_text(encoding="utf-8"))

def list_bindings(phase=None):
    items=_bindings()["bindings"]
    if phase: items=[b for b in items if b["phase"]==phase]
    return items

def get_binding(bid):
    for b in _bindings()["bindings"]:
        if b["id"]==bid: return b
    raise CoreError("not_found", f"binding not found: {bid}", exit_code=4)

def _sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()

def file_inventory():
    out=[]
    for plat, pairs in PLATFORM_FILES.items():
        for src,_ in pairs:
            p=REPO_ROOT/src
            out.append({"platform":plat,"path":src,"exists":p.exists(),
                        "sha256":_sha(p) if p.exists() else None})
    out.append({"platform":"shared","path":"config/bindings.json","exists":(REPO_ROOT/"config"/"bindings.json").exists(),
                "sha256":_sha(REPO_ROOT/"config"/"bindings.json") if (REPO_ROOT/"config"/"bindings.json").exists() else None})
    return out

def _path_kind(path):
    """Inspect from the requested home down without following a link or junction."""
    home = state_home()
    current = home
    parts = path.relative_to(home).parts
    for index in range(len(parts) + 1):
        if index:
            current = current / parts[index - 1]
        try:
            info = current.lstat()
        except FileNotFoundError:
            return "missing"
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
            return "linked"
        if index < len(parts) and not stat.S_ISDIR(info.st_mode):
            return "unsupported"
    return "file" if stat.S_ISREG(info.st_mode) else "unsupported"


def _safe_file(path):
    kind = _path_kind(path)
    if kind not in {"file", "missing"}:
        raise CoreError("unsafe_path", f"リンクまたは通常ファイル以外のパスを保持しました: {path}")
    return kind == "file"


def _receipts_path():
    return state_home() / ".hypercapslock" / "installations.json"


def _load_json_map(path):
    if not _safe_file(path):
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (UnicodeError, ValueError) as error:
        raise CoreError("invalid_state", f"管理記録を読み取れません: {path}") from error
    if not isinstance(data, dict):
        raise CoreError("invalid_state", f"管理記録を読み取れません: {path}")
    return data


def _valid_digest(value):
    return isinstance(value, str) and len(value) == 64 and all(c in "0123456789abcdef" for c in value)


def _load_receipts():
    records = _load_json_map(_receipts_path())
    for record in records.values():
        if not isinstance(record, dict) or not {"installed_sha256", "original_sha256", "original_mode"} <= record.keys():
            raise CoreError("invalid_state", f"管理記録を確認してください: {_receipts_path()}")
        original = record["original_sha256"]
        mode = record["original_mode"]
        valid_original = (original is None and mode is None) or (
            _valid_digest(original) and type(mode) is int and 0 <= mode <= 0o7777
        )
        pending = record.get("pending_from")
        saved_edit = record.get("saved_edit_sha256")
        if saved_edit is not None and not _valid_digest(saved_edit):
            raise CoreError("invalid_state", f"編集版の退避記録を確認してください: {_receipts_path()}")
        if not _valid_digest(record["installed_sha256"]) or not valid_original or (pending is not None and not _valid_digest(pending)):
            raise CoreError("invalid_state", f"管理記録を確認してください: {_receipts_path()}")
    return records


def _backup_path(destination, receipt):
    digest = receipt["original_sha256"]
    return _receipts_path().parent / "backups" / destination / digest if digest else None


def _restoration_state(destination, receipt, kind, current):
    if not receipt:
        return {"state": "unmanaged", "possible": None}
    backup = _backup_path(destination, receipt)
    result = {"state": "remove_managed", "possible": True}
    if backup:
        backup_state = _path_kind(backup)
        if backup_state == "file":
            backup_state = "verified" if _sha(backup) == receipt["original_sha256"] else "changed"
        result.update(backup=str(backup), backup_state=backup_state)
        if current == receipt["original_sha256"]:
            result["state"] = "original_in_place"
        elif backup_state == "verified":
            result["state"] = "from_backup"
        else:
            result.update(state="backup_unavailable", possible=False)
    if kind in {"linked", "unsupported"}:
        result.update(state="unsafe_target", possible=False)
    return result


def _inspect_target(source, destination, receipt, source_hash=None):
    target = state_home() / destination
    kind = _path_kind(target)
    current = _sha(target) if kind == "file" else None
    source_path = REPO_ROOT / source
    expected = source_hash or (_sha(source_path) if source_path.is_file() else None)
    if kind in {"linked", "unsupported"}:
        status = kind
    elif kind == "missing":
        status = "missing"
    elif receipt and current == receipt["installed_sha256"]:
        status = "managed" if current == expected else "update_available"
    elif receipt and "pending_from" in receipt and current == receipt["pending_from"]:
        status = "interrupted"
    elif receipt:
        status = "modified"
    else:
        status = "unmanaged_matching" if current == expected else "unmanaged"
    return {"target": str(target), "source": source, "state": status, "exists": kind != "missing",
            "installed": kind == "file", "managed": receipt is not None,
            "sha256": expected, "current_sha256": current,
            "matches_source": kind == "file" and current == expected,
            "restoration": _restoration_state(destination, receipt, kind, current)}


def installed_state():
    receipts = _load_receipts()
    return {platform: [{**_inspect_target(src, dst, receipts.get(dst)), "target": dst} for src, dst in pairs]
            for platform, pairs in PLATFORM_FILES.items()}


def status():
    return {"app":"hyper-capslock","app_version":APP_VERSION,"schema_version":SCHEMA_VERSION,
            "agent_level":AGENT_LEVEL,"bindings_count":len(_bindings()["bindings"]),
            "files":file_inventory(),"installed":installed_state()}

def _history_path(): return state_home()/".hypercapslock"/"history.jsonl"

def _history_record(event, detail):
    return {"at": _now(), "event": event, "detail": detail, "request_id": uuid.uuid4().hex[:12]}


def record_history(event, detail):
    record = _history_record(event, detail)
    with _state_lock():
        _safe_file(_history_path())
        with _history_path().open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(record, ensure_ascii=False) + "\n")
    return record


def history(limit=20):
    hp=_history_path()
    if not _safe_file(hp): return []
    lines=[json.loads(x) for x in hp.read_text(encoding="utf-8").splitlines() if x.strip()]
    return lines[-limit:]

def _idem_path(): return state_home()/".hypercapslock"/"idempotency.json"


@contextmanager
def _state_lock():
    directory = _history_path().parent
    lock_path = directory / "operations.lock"
    _safe_file(lock_path)
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    with lock_path.open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
        # Closing the descriptor releases the OS lock, including on process exit.
        yield


def _publish_files(changes, modes=None, expected_files=None):
    """Stage every replacement beside its destination and roll back failed commits."""
    with ExitStack() as cleanup:
        staged = []
        for target, content in changes:
            _safe_file(target)
            target.parent.mkdir(parents=True, exist_ok=True)
            folder = Path(cleanup.enter_context(tempfile.TemporaryDirectory(dir=target.parent, prefix=".hypercapslock-stage-")))
            old = None
            if target.is_symlink() or target.exists():
                old = folder / "original"
                shutil.copy2(target, old, follow_symlinks=False)
            new = folder / "replacement"
            if content is not None:
                new.write_bytes(content)
                if old is not None:
                    shutil.copymode(old, new)
                if modes and target in modes:
                    new.chmod(modes[target])
            staged.append((target, new if content is not None else None, old))

        with ExitStack() as rollback:
            for target, new, old in staged:
                exists = _safe_file(target)
                if expected_files and target in expected_files:
                    current = _sha(target) if exists else None
                    if current != expected_files[target]:
                        raise CoreError("install_changed", f"計画作成後に変更されました: {target}")
                if new is None:
                    target.unlink(missing_ok=True)
                else:
                    os.replace(new, target)
                if old is None:
                    rollback.callback(target.unlink, missing_ok=True)
                else:
                    rollback.callback(os.replace, old, target)
            rollback.pop_all()


def _history_change(event, detail):
    path = _history_path()
    previous = path.read_bytes() if _safe_file(path) else b""
    entry = json.dumps(_history_record(event, detail), ensure_ascii=False) + "\n"
    return path, previous + entry.encode("utf-8")


def _platform_files(platform):
    if platform not in PLATFORM_FILES:
        raise CoreError("invalid_input", f"unknown platform: {platform}", exit_code=1)
    return PLATFORM_FILES[platform]


def _json_bytes(value):
    return json.dumps(value, ensure_ascii=False, indent=2).encode("utf-8")


def _backup_ok(destination, receipt):
    backup = _backup_path(destination, receipt)
    return backup is None or (_path_kind(backup) == "file" and _sha(backup) == receipt["original_sha256"])


def _install_action(entry, replace_existing):
    state = entry["state"]
    if state == "missing":
        return "create"
    if state in {"managed", "unmanaged_matching"}:
        return "keep"
    if state in {"update_available", "interrupted"}:
        return "update"
    if state == "unmanaged":
        return "backup_and_replace" if replace_existing else "needs_replace_confirmation"
    return "preserve_" + state


def install(platform, dry_run=False, idempotency_key=None, replace_existing=False):
    with (nullcontext() if dry_run else _state_lock()):
        receipts = _load_receipts()
        intent = dict(receipts)
        settled = dict(receipts)
        actions = []
        backups, writes, modes, expected = [], [], {}, {}
        for source, destination in _platform_files(platform):
            source_path = REPO_ROOT / source
            if not source_path.is_file():
                raise CoreError("config_missing", f"配布元が見つかりません: {source}")
            content = source_path.read_bytes()
            receipt = receipts.get(destination)
            entry = _inspect_target(source, destination, receipt, hashlib.sha256(content).hexdigest())
            action = _install_action(entry, replace_existing)
            if receipt and receipt["original_sha256"] is not None:
                entry["backup"] = str(_backup_path(destination, receipt))
                if entry["restoration"].get("backup_state") != "verified" and action not in {"preserve_linked", "preserve_unsupported"}:
                    action = "preserve_backup_conflict"
            entry["action"] = action
            actions.append(entry)
            target = Path(entry["target"])
            if action not in {"create", "update", "backup_and_replace"}:
                if receipt and action == "keep" and "pending_from" in receipt:
                    settled[destination] = {k: v for k, v in receipt.items() if k != "pending_from"}
                continue

            if receipt is None:
                receipt = {"original_sha256": None, "original_mode": None}
            if action == "backup_and_replace":
                receipt = {"original_sha256": entry["current_sha256"],
                           "original_mode": stat.S_IMODE(target.stat().st_mode)}
                backup = _backup_path(destination, receipt)
                entry["backup"] = str(backup)
                if _path_kind(backup) != "missing":
                    if not _backup_ok(destination, receipt):
                        entry["action"] = "preserve_backup_conflict"
                        continue
                elif not dry_run:
                    original = target.read_bytes()
                    if hashlib.sha256(original).hexdigest() != receipt["original_sha256"]:
                        raise CoreError("install_changed", f"バックアップ作成中に変更されました: {target}")
                    backups.append((backup, original))
                    modes[backup] = 0o600
                    expected[backup] = None
            updated = {"original_sha256": receipt["original_sha256"],
                       "original_mode": receipt["original_mode"], "installed_sha256": entry["sha256"]}
            # Record the safe previous state before replacing a destination. A retry can
            # finish an interrupted update while still refusing an unrelated user edit.
            intent[destination] = {**updated, "pending_from": entry["current_sha256"]}
            settled[destination] = updated
            writes.append((target, content))
            expected[target] = entry["current_sha256"]

        blocked = any(a["action"].startswith(("preserve_", "needs_")) for a in actions)
        plan = {"platform": platform, "dry_run": dry_run, "actions": actions,
                "installed": not dry_run and not blocked, "can_apply": not blocked}
        if dry_run:
            return plan
        cache = _load_json_map(_idem_path()) if idempotency_key else {}
        previous = cache.get(idempotency_key)
        if previous:
            fingerprint = [(a["source"], a["target"], a["sha256"]) for a in actions]
            old = [(a["source"], a["target"], a["sha256"]) for a in previous["actions"]]
            if previous["platform"] != platform or fingerprint != old:
                raise CoreError("idempotency_conflict", "この冪等キーは別の導入要求に使用済みです。", 1)
            if blocked or not all(a["matches_source"] for a in actions):
                raise CoreError("install_changed", "前回の導入先が変更されています。計画を確認してください。", details={**plan, "installed": False, "can_apply": False})
            return {**plan, "idempotent_replay": True}
        if blocked:
            raise CoreError("install_conflict", "既存の設定を保持しました。各ファイルの操作と対処方法を確認してください。", details=plan)

        changes = list(backups)
        if intent != receipts:
            changes.append((_receipts_path(), _json_bytes(intent)))
        changes.extend(writes)
        if settled != intent:
            changes.append((_receipts_path(), _json_bytes(settled)))
        if idempotency_key:
            cache[idempotency_key] = plan
            changes.append((_idem_path(), _json_bytes(cache)))
        changes.append(_history_change("install", {"platform": platform, "targets": [a["target"] for a in actions]}))
        _publish_files(changes, modes=modes, expected_files=expected)
        return plan


def _saved_edit_path(destination, digest):
    return _receipts_path().parent / "saved-edits" / digest / destination


def uninstall(platform, dry_run=False, keep_edits=False):
    with (nullcontext() if dry_run else _state_lock()):
        receipts = _load_receipts()
        remaining = dict(receipts)
        intent = dict(receipts)
        saved_edits = []
        actions, writes, backups, modes, expected = [], [], [], {}, {}
        for source, destination in _platform_files(platform):
            receipt = receipts.get(destination)
            entry = _inspect_target(source, destination, receipt)
            actions.append(entry)
            if not receipt:
                entry["action"] = "keep_unmanaged" if entry["exists"] else "absent"
                continue
            target = Path(entry["target"])
            backup = _backup_path(destination, receipt)
            if backup:
                entry["backup"] = str(backup)
            if entry["restoration"]["state"] == "backup_unavailable":
                entry["action"] = "preserve_backup_conflict"
                continue
            if entry["state"] in {"unsupported", "linked"}:
                entry["action"] = "preserve_" + entry["state"]
                continue
            if receipt.get("saved_edit_sha256"):
                saved = _saved_edit_path(destination, receipt["saved_edit_sha256"])
                entry["saved_edits"] = str(saved)
                if _path_kind(saved) != "file" or _sha(saved) != receipt["saved_edit_sha256"]:
                    entry["action"] = "preserve_edit_conflict"
                    continue
            has_edits = entry["state"] == "modified" and entry["current_sha256"] != receipt["original_sha256"]
            if has_edits:
                digest = entry["current_sha256"]
                saved = _saved_edit_path(destination, digest)
                entry["saved_edits"] = str(saved)
                if not keep_edits:
                    entry["action"] = "preserve_modified"
                    continue
                kind = _path_kind(saved)
                if kind == "missing":
                    if not dry_run:
                        content = target.read_bytes()
                        if hashlib.sha256(content).hexdigest() != digest:
                            raise CoreError("install_changed", f"編集版の退避中に変更されました: {target}")
                        saved_edits.append((saved, content))
                        modes[saved] = 0o600
                        expected[saved] = None
                elif kind != "file" or _sha(saved) != digest:
                    entry["action"] = "preserve_edit_conflict"
                    continue
                intent[destination] = {**receipt, "saved_edit_sha256": digest}

            if backup and entry["current_sha256"] == receipt["original_sha256"]:
                entry["action"] = "already_restored"
            elif backup:
                entry["action"] = "save_edits_and_restore" if has_edits else "restore_original"
                writes.append((target, backup.read_bytes()))
                modes[target] = receipt["original_mode"]
            elif entry["exists"]:
                entry["action"] = "save_edits_and_remove" if has_edits else "remove_managed"
                writes.append((target, None))
            else:
                entry["action"] = "absent"
            expected[target] = entry["current_sha256"]
            if backup and entry["restoration"]["backup_state"] == "verified":
                backups.append((backup, None))
                expected[backup] = receipt["original_sha256"]
            del remaining[destination]

        blocked = any(a["action"].startswith("preserve_") for a in actions)
        plan = {"platform": platform, "dry_run": dry_run, "targets": actions, "can_apply": not blocked}
        if dry_run:
            return plan
        if blocked:
            raise CoreError("uninstall_conflict", "編集内容を保持しました。表示されたパスを確認してください。", details=plan)
        changes = list(saved_edits)
        if intent != receipts:
            changes.append((_receipts_path(), _json_bytes(intent)))
        changes.extend(writes)
        if remaining != receipts:
            changes.append((_receipts_path(), _json_bytes(remaining)))
        changes.extend(backups)
        changes.append(_history_change("uninstall", {"platform": platform, "saved_edits": [
            a["saved_edits"] for a in actions if "saved_edits" in a
        ]}))
        _publish_files(changes, modes=modes, expected_files=expected)
        return plan


def _repository_checks(platform):
    checks=[]
    try:
        b=_bindings(); ids=[x["id"] for x in b["bindings"]]
        checks.append({"name":"bindings-parse","ok":True})
        checks.append({"name":"binding-ids-unique","ok":len(ids)==len(set(ids))})
        checks.append({"name":"binding-ids-stable-prefix","ok":all(i.startswith("binding:") for i in ids)})
    except Exception as e:
        checks.append({"name":"bindings-parse","ok":False,"reason":str(e)})
    if platform in {None, "mac"}:
        path = REPO_ROOT / PLATFORM_FILES["mac"][0][0]
        try:
            config = json.loads(path.read_text(encoding="utf-8"))
            checks.append({"name": "karabiner-rules", "ok": bool(config.get("rules"))})
        except (OSError, ValueError, AttributeError) as error:
            checks.append({"name": "karabiner-rules", "ok": False, "reason": str(error)})
    files = ["docs/AGENT_GUIDE.md", "docs/agent-manifest.json"]
    if platform in {None, "windows"}:
        files.extend(src for src, _ in PLATFORM_FILES["windows"])
    for filename in files:
        checks.append({"name": "exists:" + filename, "ok": (REPO_ROOT / filename).is_file()})
    return checks


RUNTIME_UNCHECKED = ["backend_running", "rule_enabled", "os_permissions", "physical_keys"]


def _platform_entries(platform):
    receipts = _load_receipts()
    platforms = [platform] if platform else PLATFORM_FILES
    return {name: [_inspect_target(src, dst, receipts.get(dst)) for src, dst in _platform_files(name)]
            for name in platforms}


def verify(platform=None):
    checks = _repository_checks(platform)
    entries = _platform_entries(platform)
    deployment_checks = []
    for name, files in entries.items():
        # A clean source checkout can verify its distribution alone. Requesting a platform
        # or finding one of its copies also requires checking every target of that platform.
        required = bool(platform) or any(f["managed"] or f["exists"] for f in files)
        for entry in files:
            deployment_checks.append({**entry, "platform": name, "required": required,
                                      "ok": entry["matches_source"] if required else None})
    repo_ok = all(c["ok"] for c in checks)
    copies = [c["ok"] for c in deployment_checks if c["required"]]
    recoveries = [c["restoration"]["possible"] for c in deployment_checks if c["managed"]]
    recovery_ok = all(recoveries) if recoveries else None
    ok = repo_ok and all(copies) and recovery_ok is not False
    record_history("verify", {"ok": ok, "repository_ok": repo_ok, "deployment_checks": len(copies),
                              "restoration_ok": recovery_ok})
    return {"ok": ok, "checks": checks, "repository_ok": repo_ok, "deployment": deployment_checks,
            "deployment_ok": all(copies) if copies else None, "restoration_ok": recovery_ok, "runtime": "unverified",
            "not_checked": RUNTIME_UNCHECKED}


def doctor(platform=None):
    entries = _platform_entries(platform)
    if not platform:
        detected = {name: files for name, files in entries.items() if any(f["managed"] or f["exists"] for f in files)}
        if not detected:
            host = {"darwin": "mac", "win32": "windows"}.get(sys.platform)
            if host:
                detected[host] = entries[host]
        entries = detected
    issues = []
    if not entries:
        issues.append({"code": "platform_required", "target": "platform",
                       "fix": "診断対象を --platform mac または --platform windows で指定してください。"})
    source_scope = next(iter(entries)) if len(entries) == 1 else None
    for check in _repository_checks(source_scope):
        if not check["ok"]:
            issues.append({"code": "config_invalid", "target": check["name"], "fix": "リポジトリの配布元を確認してください。"})
    restoration_issues = []
    for name, files in entries.items():
        for entry in files:
            if not entry["matches_source"]:
                missing = entry["state"] == "missing"
                issues.append({"code": "not_installed" if missing else "copy_mismatch", "target": entry["target"],
                               "state": entry["state"],
                               "fix": f"install --platform {name} --dry-run で差分を確認してください。"})
            recovery = entry["restoration"]
            if recovery["possible"] is False:
                if recovery["state"] == "backup_unavailable":
                    remedy = (f"元の内容をバックアップ先 {recovery['backup']} または導入先に戻し、"
                              f"uninstall --platform {name} --dry-run で再確認してください。")
                else:
                    remedy = "導入先と親フォルダがリンクや特殊ファイルになっていないか確認してください。"
                restoration_issues.append({"code": "restore_unavailable", "target": entry["target"],
                                           "restoration": recovery, "fix": remedy})
    files_ready = not issues
    issues.extend(restoration_issues)
    managed = any(f["managed"] for files in entries.values() for f in files)
    recovery_ready = not restoration_issues if managed else None
    issues.append({"code": "human_only", "target": "runtime",
                   "fix": "利用する設定を有効にし、権限と実際のキー動作を利用環境で確認してください。"})
    return {"platform": platform, "platforms": list(entries), "issues": issues,
            "ready": files_ready and not restoration_issues, "config_files_ready": files_ready,
            "restoration_ready": recovery_ready, "deployment": entries, "runtime": "unverified",
            "not_checked": RUNTIME_UNCHECKED}


def export():
    return {"files":file_inventory(),"bindings":list_bindings()}
