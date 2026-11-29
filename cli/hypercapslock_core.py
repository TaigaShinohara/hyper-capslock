"""Shared core for HyperCapsLock. GUI-less: the CLI (and any future
front-end) must go through this module — no second implementation."""
import hashlib, json, os, shutil, tempfile, uuid
from contextlib import ExitStack, contextmanager, nullcontext
from datetime import datetime, timezone
from pathlib import Path

SCHEMA_VERSION = 1
APP_VERSION = "0.2.0"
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
    def __init__(self, code, message, exit_code=2, retryable=False):
        super().__init__(message); self.code=code; self.message=message
        self.exit_code=exit_code; self.retryable=retryable

def state_home():
    return Path(os.environ.get("HYPERCAPSLOCK_HOME", str(Path.home())))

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

def installed_state():
    home=state_home(); res={}
    for plat,pairs in PLATFORM_FILES.items():
        res[plat]=[{"target":dst,"installed":(home/dst).is_file()} for _,dst in pairs]
    return res

def status():
    return {"app":"hyper-capslock","app_version":APP_VERSION,"schema_version":SCHEMA_VERSION,
            "agent_level":AGENT_LEVEL,"bindings_count":len(_bindings()["bindings"]),
            "files":file_inventory(),"installed":installed_state()}

def _history_path(): return state_home()/".hypercapslock"/"history.jsonl"

def _history_record(event, detail):
    return {"at": _now(), "event": event, "detail": detail, "request_id": uuid.uuid4().hex[:12]}


def record_history(event, detail):
    record = _history_record(event, detail)
    with _state_lock(), _history_path().open("a", encoding="utf-8") as stream:
        stream.write(json.dumps(record, ensure_ascii=False) + "\n")
    return record


def history(limit=20):
    hp=_history_path()
    if not hp.exists(): return []
    lines=[json.loads(x) for x in hp.read_text(encoding="utf-8").splitlines() if x.strip()]
    return lines[-limit:]

def _idem_path(): return state_home()/".hypercapslock"/"idempotency.json"


@contextmanager
def _state_lock():
    directory = _history_path().parent
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "operations.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
        # Closing the descriptor releases the OS lock, including on process exit.
        yield


def _publish_files(changes):
    """Stage every replacement beside its destination and roll back failed commits."""
    with ExitStack() as cleanup:
        staged = []
        for target, content in changes:
            target.parent.mkdir(parents=True, exist_ok=True)
            folder = Path(cleanup.enter_context(tempfile.TemporaryDirectory(dir=target.parent)))
            old = None
            if target.is_symlink() or target.exists():
                old = folder / "original"
                shutil.copy2(target, old, follow_symlinks=False)
            new = folder / "replacement"
            if content is not None:
                new.write_bytes(content)
                if old is not None:
                    shutil.copymode(old, new)
            staged.append((target, new if content is not None else None, old))

        with ExitStack() as rollback:
            for target, new, old in staged:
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
    previous = path.read_bytes() if path.exists() else b""
    entry = json.dumps(_history_record(event, detail), ensure_ascii=False) + "\n"
    return path, previous + entry.encode("utf-8")


def _platform_files(platform):
    if platform not in PLATFORM_FILES:
        raise CoreError("invalid_input", f"unknown platform: {platform}", exit_code=1)
    return PLATFORM_FILES[platform]


def install(platform, dry_run=False, idempotency_key=None):
    actions = []
    changes = []
    for source, destination in _platform_files(platform):
        path = REPO_ROOT / source
        if not path.is_file():
            raise CoreError("config_missing", f"source missing: {source}")
        content = path.read_bytes()
        target = state_home() / destination
        actions.append({"source": source, "target": str(target), "sha256": hashlib.sha256(content).hexdigest()})
        # Preserve a user's symlink when updating a linked config file.
        changes.append((target.resolve(), content))

    result = {"platform": platform, "dry_run": dry_run, "actions": actions, "installed": not dry_run}
    if dry_run:
        return result

    with _state_lock():
        if idempotency_key:
            cache_path = _idem_path()
            cache = json.loads(cache_path.read_text(encoding="utf-8")) if cache_path.exists() else {}
            previous = cache.get(idempotency_key)
            if previous is not None:
                if previous != result:
                    raise CoreError("idempotency_conflict", "key already used for a different install", 1)
                if not all(path.is_file() and _sha(path) == action["sha256"]
                           for (path, _), action in zip(changes, actions)):
                    raise CoreError("install_changed", "installed files changed; use a new key to reinstall")
                return {**previous, "idempotent_replay": True}
            cache[idempotency_key] = result
            changes.append((cache_path, json.dumps(cache, ensure_ascii=False).encode("utf-8")))
        changes.append(_history_change("install", {"platform": platform, "targets": [a["target"] for a in actions]}))
        _publish_files(changes)
    return result


def uninstall(platform, dry_run=False):
    paths = [state_home() / dst for _, dst in _platform_files(platform)]
    with (nullcontext() if dry_run else _state_lock()):
        removed = [{"target": str(path), "exists": path.exists() or path.is_symlink()} for path in paths]
        if not dry_run:
            changes = [(Path(entry["target"]), None) for entry in removed if entry["exists"]]
            changes.append(_history_change("uninstall", {"platform": platform}))
            _publish_files(changes)
    return {"platform": platform, "dry_run": dry_run, "targets": removed}


def verify():
    checks=[]
    try:
        b=_bindings(); ids=[x["id"] for x in b["bindings"]]
        checks.append({"name":"bindings-parse","ok":True})
        checks.append({"name":"binding-ids-unique","ok":len(ids)==len(set(ids))})
        checks.append({"name":"binding-ids-stable-prefix","ok":all(i.startswith("binding:") for i in ids)})
    except Exception as e:
        checks.append({"name":"bindings-parse","ok":False,"reason":str(e)})
    kp=REPO_ROOT/"mac"/"karabiner"/"hyper-capslock.json"
    try:
        json.loads(kp.read_text(encoding="utf-8")); checks.append({"name":"karabiner-json-valid","ok":True})
    except Exception as e:
        checks.append({"name":"karabiner-json-valid","ok":False,"reason":str(e)})
    for f in ["windows/kanata/hyper-capslock.kbd","windows/autohotkey/HyperCapsLock.ahk","docs/AGENT_GUIDE.md","docs/agent-manifest.json"]:
        checks.append({"name":f"exists:{f}","ok":(REPO_ROOT/f).exists()})
    ok=all(c["ok"] for c in checks)
    record_history("verify",{"ok":ok,"checks":len(checks)})
    return {"ok":ok,"checks":checks}

def doctor(platform=None):
    issues=[]
    for item in file_inventory():
        if not item["exists"]: issues.append({"code":"config_missing","target":item["path"],"fix":"restore the file from the repo"})
    plats=[platform] if platform else list(PLATFORM_FILES)
    for plat in plats:
        if plat not in PLATFORM_FILES: raise CoreError("invalid_input",f"unknown platform: {plat}",1)
        for entry in installed_state()[plat]:
            if not entry["installed"]:
                issues.append({"code":"not_installed","target":entry["target"],"fix":f"run: hypercapslock install --platform {plat} --dry-run, then without --dry-run"})
    issues.append({"code":"human_only","target":"os-permission-grant","fix":"human must approve Karabiner driver/input-monitoring or Windows UAC/driver dialogs (see AGENT_GUIDE)"})
    return {"platform":platform,"issues":issues,"ready":not any(i["code"] in {"config_missing", "not_installed"} for i in issues)}

def export():
    return {"files":file_inventory(),"bindings":list_bindings()}
