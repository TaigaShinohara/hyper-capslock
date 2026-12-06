import json, os, subprocess, sys, tempfile, unittest
from pathlib import Path
from unittest.mock import patch
ROOT = Path(__file__).resolve().parent.parent
CLI = [sys.executable, str(ROOT/"cli"/"hypercapslock.py")]

def run(args, home):
    env = dict(os.environ, HYPERCAPSLOCK_HOME=str(home))
    r = subprocess.run(CLI+args, capture_output=True, encoding="utf-8", env=env)
    return r

class TestVersion(unittest.TestCase):
    def test_cli_and_app_versions_match_version_file(self):
        import plistlib
        sys.path.insert(0, str(ROOT/"cli"))
        import hypercapslock_core as core
        canonical = (ROOT/"VERSION").read_text(encoding="utf-8").strip()
        with open(ROOT/"mac"/"HyperCapsLockApp"/"Resources"/"Info.plist","rb") as f:
            plist_version = plistlib.load(f)["CFBundleShortVersionString"]
        self.assertEqual(core.APP_VERSION, canonical)
        self.assertEqual(plist_version, canonical)

class TestCLI(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)

    def test_status(self):
        r = run(["status","--json"], self.home); d=json.loads(r.stdout)
        self.assertEqual(r.returncode,0); self.assertTrue(d["ok"]); self.assertEqual(d["data"]["bindings_count"],22)
    def test_list_get(self):
        r=run(["list","--phase","starter","--json"], self.home); d=json.loads(r.stdout)
        self.assertTrue(all(b["phase"]=="starter" for b in d["data"]["bindings"]))
        r=run(["get","binding:hyper-c","--json"], self.home); self.assertEqual(json.loads(r.stdout)["data"]["key"],"Hyper+C")
        r=run(["get","binding:nope","--json"], self.home); self.assertEqual(r.returncode,4)
    def test_install_dryrun_idempotent_uninstall(self):
        r=run(["install","--platform","mac","--dry-run","--json"], self.home); self.assertTrue(json.loads(r.stdout)["data"]["dry_run"])
        self.assertFalse((self.home/".config").exists())
        run(["install","--platform","mac","--idempotency-key","k1","--json"], self.home)
        target=self.home/".config"/"karabiner"/"assets"/"complex_modifications"/"hyper-capslock.json"; self.assertTrue(target.exists())
        r=run(["install","--platform","mac","--idempotency-key","k1","--json"], self.home)
        self.assertTrue(json.loads(r.stdout)["data"].get("idempotent_replay"))
        r=run(["uninstall","--platform","mac","--json"], self.home); self.assertEqual(r.returncode,1)
        r=run(["uninstall","--platform","mac","--yes","--json"], self.home); self.assertEqual(r.returncode,0); self.assertFalse(target.exists())
    def test_previous_key_must_match_request_and_current_files(self):
        key = ["--idempotency-key", "shared", "--json"]
        mac = ["install", "--platform", "mac"]
        windows = ["install", "--platform", "windows"]
        self.assertEqual(run(mac + key, self.home).returncode, 0)
        conflict = run(windows + key, self.home)
        self.assertEqual(json.loads(conflict.stdout)["error"]["code"], "idempotency_conflict")
        self.assertFalse((self.home / "hyper-capslock").exists())
        for args, platform in [(mac, "mac"), (windows, "windows")]:
            plan = json.loads(run(args + ["--dry-run"] + key, self.home).stdout)["data"]
            self.assertEqual(plan["platform"], platform)
            self.assertTrue(plan["dry_run"])
            self.assertFalse(plan["installed"])
        self.assertEqual(run(["uninstall", "--platform", "mac", "--yes"], self.home).returncode, 0)
        stale = run(mac + key, self.home)
        self.assertEqual(json.loads(stale.stdout)["error"]["code"], "install_changed")

    def test_install_stages_both_windows_targets_before_replacing_either(self):
        root = self.home / "hyper-capslock"
        first = root / "kanata/hyper-capslock.kbd"
        first.parent.mkdir(parents=True)
        first.write_text("custom")
        (root / "autohotkey").write_text("existing file")
        failed = run(["install", "--platform", "windows", "--json"], self.home)
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual(first.read_text(), "custom")
        self.assertFalse((self.home / ".hypercapslock/history.jsonl").exists())

    def test_failure_during_publication_rolls_back_config_and_metadata(self):
        sys.path.insert(0, str(ROOT / "cli"))
        self.addCleanup(sys.path.remove, str(ROOT / "cli"))
        import hypercapslock_core as core
        first = self.home / core.PLATFORM_FILES["windows"][0][1]
        second = self.home / core.PLATFORM_FILES["windows"][1][1]
        first.parent.mkdir(parents=True)
        first.write_text("original")
        replace = os.replace

        def fail_history(source, target):
            if target.name == "history.jsonl":
                raise OSError("simulated write failure")
            replace(source, target)

        with patch.dict(os.environ, HYPERCAPSLOCK_HOME=str(self.home)), patch.object(os, "replace", fail_history):
            with self.assertRaises(OSError):
                core.install("windows", idempotency_key="rollback", replace_existing=True)
        self.assertEqual(first.read_text(), "original")
        self.assertFalse(second.exists())
        self.assertFalse((self.home / ".hypercapslock/idempotency.json").exists())

    def test_concurrent_requests_with_same_key_are_applied_once(self):
        from concurrent.futures import ThreadPoolExecutor
        args = ["install", "--platform", "windows", "--idempotency-key", "same", "--json"]
        with ThreadPoolExecutor(max_workers=4) as pool:
            results = list(pool.map(lambda _: run(args, self.home), range(4)))
        self.assertTrue(all(r.returncode == 0 for r in results))
        self.assertEqual(sum(bool(json.loads(r.stdout)["data"].get("idempotent_replay")) for r in results), 3)
        history = json.loads(run(["history", "--json"], self.home).stdout)["data"]["history"]
        self.assertEqual([entry["event"] for entry in history], ["install"])

    def test_doctor_ready_requires_installation_on_requested_platform(self):
        command = ["doctor", "--platform", "windows", "--json"]
        self.assertFalse(json.loads(run(command, self.home).stdout)["data"]["ready"])
        self.assertEqual(run(["install", "--platform", "windows"], self.home).returncode, 0)
        self.assertTrue(json.loads(run(command, self.home).stdout)["data"]["ready"])

    def test_verify_doctor_history(self):
        r=run(["verify","--json"], self.home); self.assertTrue(json.loads(r.stdout)["data"]["ok"])
        r=run(["doctor","--json"], self.home); self.assertEqual(r.returncode,0)
        r=run(["history","--json"], self.home); self.assertTrue(json.loads(r.stdout)["ok"])
    def test_redirected_output_is_utf8_with_legacy_code_page(self):
        with patch.dict(os.environ, PYTHONIOENCODING="cp1252"):
            help_text = run(["--help"], self.home)
            listed = run(["list", "--phase", "starter", "--json"], self.home)
        self.assertEqual(help_text.returncode, 0)
        self.assertIn("開発", help_text.stdout)
        self.assertEqual(listed.returncode, 0)
        self.assertIn("チャット", json.loads(listed.stdout)["data"]["bindings"][0]["label"])

    def test_unmanaged_config_requires_explicit_backup_and_restores_original(self):
        mac = ["--platform", "mac"]
        install = ["install"] + mac
        remove = ["uninstall"] + mac + ["--yes"]
        plan = json.loads(run(install + ["--dry-run", "--json"], self.home).stdout)["data"]
        target = Path(plan["actions"][0]["target"])
        target.parent.mkdir(parents=True)
        original = b"personal config\r\n"
        target.write_bytes(original)
        target.chmod(0o640)
        original_mode = target.stat().st_mode
        dry = run(install + ["--dry-run"], self.home)
        self.assertIn(str(target), dry.stdout)
        self.assertIn("--replace-existing", dry.stdout)
        self.assertFalse((self.home / ".hypercapslock").exists())
        self.assertNotEqual(run(install, self.home).returncode, 0)
        self.assertEqual(target.read_bytes(), original)
        saved = json.loads(run(install + ["--replace-existing", "--json"], self.home).stdout)["data"]
        backup = Path(saved["actions"][0]["backup"])
        self.assertEqual(backup.read_bytes(), original)
        self.assertNotEqual(target.read_bytes(), original)
        self.assertEqual(run(install, self.home).returncode, 0)
        self.assertIn("復元", run(remove + ["--dry-run"], self.home).stdout)
        self.assertEqual(run(remove, self.home).returncode, 0)
        self.assertEqual(target.read_bytes(), original)
        self.assertEqual(target.stat().st_mode, original_mode)
        self.assertFalse(backup.exists())
        self.assertEqual(run(remove, self.home).returncode, 0)
        self.assertEqual(target.read_bytes(), original)

    def test_edited_copy_preserves_entire_platform_and_original_until_resolved(self):
        install = ["install", "--platform", "windows", "--replace-existing"]
        remove = ["uninstall", "--platform", "windows", "--yes"]
        plan = json.loads(run(install + ["--dry-run", "--json"], self.home).stdout)["data"]["actions"]
        first, second = [Path(a["target"]) for a in plan]
        first.parent.mkdir(parents=True)
        first.write_bytes(b"prior")
        self.assertEqual(run(install, self.home).returncode, 0)
        first.write_bytes(b"my edits")
        for command in [install, remove]:
            self.assertNotEqual(run(command, self.home).returncode, 0)
            self.assertEqual(first.read_bytes(), b"my edits")
            self.assertTrue(second.is_file())
        moved = self.home / "my-edits"
        first.rename(moved)
        self.assertEqual(run(remove, self.home).returncode, 0)
        self.assertEqual(first.read_bytes(), b"prior")
        self.assertEqual(moved.read_bytes(), b"my edits")
        self.assertFalse(second.exists())

    def test_unmanaged_matching_legacy_copy_keeps_ownership(self):
        args = ["--platform", "mac", "--json"]
        plan = json.loads(run(["install", "--dry-run"] + args, self.home).stdout)["data"]["actions"][0]
        source, target = ROOT / plan["source"], Path(plan["target"])
        target.parent.mkdir(parents=True)
        target.write_bytes(source.read_bytes())
        self.assertEqual(run(["install"] + args, self.home).returncode, 0)
        removal = json.loads(run(["uninstall", "--yes"] + args, self.home).stdout)["data"]
        self.assertEqual(removal["targets"][0]["action"], "keep_unmanaged")
        self.assertEqual(target.read_bytes(), source.read_bytes())

    def test_linked_target_or_parent_is_never_followed(self):
        install = ["install", "--platform", "mac", "--replace-existing"]
        remove = ["uninstall", "--platform", "mac", "--yes"]
        plan = json.loads(run(install + ["--dry-run", "--json"], self.home).stdout)["data"]
        target = Path(plan["actions"][0]["target"])
        target.parent.mkdir(parents=True)
        outside = self.home / "unrelated"
        outside.write_bytes(b"keep")
        try:
            target.symlink_to(outside)
        except OSError as error:
            self.skipTest(f"symlink unavailable: {error}")
        for destination in [outside, self.home / "dangling"]:
            target.unlink()
            target.symlink_to(destination)
            self.assertNotEqual(run(install, self.home).returncode, 0)
            self.assertEqual(run(remove, self.home).returncode, 0)
            self.assertTrue(target.is_symlink())
        target.unlink()
        target.parent.rmdir()
        elsewhere = self.home / "another-directory"
        elsewhere.mkdir()
        target.parent.symlink_to(elsewhere, target_is_directory=True)
        self.assertNotEqual(run(install, self.home).returncode, 0)
        self.assertEqual(list(elsewhere.iterdir()), [])
        self.assertEqual(outside.read_bytes(), b"keep")

    def test_diagnostics_separate_presence_hash_and_runtime(self):
        options = ["--platform", "mac", "--json"]
        self.assertIsNone(json.loads(run(["verify", "--json"], self.home).stdout)["data"]["deployment_ok"])
        self.assertNotEqual(run(["verify"] + options, self.home).returncode, 0)
        plan = json.loads(run(["install"] + options, self.home).stdout)["data"]
        verified = json.loads(run(["verify"] + options, self.home).stdout)["data"]
        self.assertTrue(verified["repository_ok"] and verified["deployment_ok"])
        self.assertEqual(verified["runtime"], "unverified")
        target = Path(plan["actions"][0]["target"])
        target.write_text("edited")
        diagnosis = json.loads(run(["doctor"] + options, self.home).stdout)["data"]
        self.assertFalse(diagnosis["ready"])
        entry = diagnosis["deployment"]["mac"][0]
        self.assertTrue(entry["installed"])
        self.assertFalse(entry["matches_source"])
        check = json.loads(run(["verify", "--json"], self.home).stdout)["error"]["details"]
        self.assertTrue(check["repository_ok"])
        self.assertFalse(check["deployment_ok"])
        self.assertIn("physical_keys", check["not_checked"])
        self.assertIn(str(target), run(["verify"], self.home).stderr)

    def test_missing_backup_refuses_uninstall_and_keeps_receipt(self):
        install = ["install", "--platform", "mac", "--replace-existing", "--json"]
        target = Path(json.loads(run(install + ["--dry-run"], self.home).stdout)["data"]["actions"][0]["target"])
        target.parent.mkdir(parents=True)
        target.write_bytes(b"local")
        result = json.loads(run(install, self.home).stdout)["data"]["actions"][0]
        backup = Path(result["backup"])
        backup.unlink()
        refusal = run(["uninstall", "--platform", "mac", "--yes", "--json"], self.home)
        self.assertEqual(json.loads(refusal.stdout)["error"]["details"]["targets"][0]["action"], "preserve_backup_conflict")
        self.assertEqual(target.read_bytes(), (ROOT / result["source"]).read_bytes())
        backup.write_bytes(b"local")
        self.assertEqual(run(["uninstall", "--platform", "mac", "--yes"], self.home).returncode, 0)
        self.assertEqual(target.read_bytes(), b"local")

    def test_interrupted_publication_can_resume_install_or_restore_original(self):
        options = ["--platform", "mac", "--json"]
        item = json.loads(run(["install", "--dry-run"] + options, self.home).stdout)["data"]["actions"][0]
        target = Path(item["target"])
        target.parent.mkdir(parents=True)
        target.write_bytes(b"original")
        script = """
import os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import hypercapslock_core as core
replace = os.replace
def interrupt(source, dest):
    if dest == Path(sys.argv[2]):
        os._exit(91)
    return replace(source, dest)
os.replace = interrupt
core.install("mac", replace_existing=True)
"""
        env = dict(os.environ, HYPERCAPSLOCK_HOME=str(self.home))
        for resume in (False, True):
            failed = subprocess.run([sys.executable, "-c", script, str(ROOT / "cli"), str(target)], env=env)
            self.assertEqual(failed.returncode, 91)
            self.assertEqual(target.read_bytes(), b"original")
            if resume:
                result = run(["install"] + options, self.home)
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertEqual(target.read_bytes(), (ROOT / item["source"]).read_bytes())
            result = run(["uninstall", "--yes"] + options, self.home)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(target.read_bytes(), b"original")

    def test_managed_update_keeps_original_backup_across_versions(self):
        sys.path.insert(0, str(ROOT / "cli"))
        self.addCleanup(sys.path.remove, str(ROOT / "cli"))
        import hypercapslock_core as core
        source, destination = core.PLATFORM_FILES["mac"][0]
        fixture = self.home / "source-repo"
        package = fixture / source
        target = self.home / destination
        package.parent.mkdir(parents=True)
        target.parent.mkdir(parents=True)
        target.write_bytes(b"original")
        with patch.dict(os.environ, HYPERCAPSLOCK_HOME=str(self.home)), patch.object(core, "REPO_ROOT", fixture):
            package.write_bytes(b"version 1")
            core.install("mac", replace_existing=True)
            package.write_bytes(b"version 2")
            self.assertEqual(core.install("mac", dry_run=True)["actions"][0]["action"], "update")
            core.install("mac")
            self.assertEqual(target.read_bytes(), b"version 2")
            core.uninstall("mac")
            self.assertEqual(target.read_bytes(), b"original")

    def test_legacy_idempotency_cache_does_not_claim_files(self):
        options = ["--platform", "mac", "--json"]
        item = json.loads(run(["install", "--dry-run"] + options, self.home).stdout)["data"]["actions"][0]
        target = Path(item["target"])
        target.parent.mkdir(parents=True)
        target.write_bytes((ROOT / item["source"]).read_bytes())
        metadata = self.home / ".hypercapslock"
        metadata.mkdir()
        legacy = {"platform": "mac", "dry_run": False, "installed": True,
                  "actions": [{k: item[k] for k in ("source", "target", "sha256")}]}
        (metadata / "idempotency.json").write_text(json.dumps({"old": legacy}))
        replay = run(["install", "--idempotency-key", "old"] + options, self.home)
        self.assertTrue(json.loads(replay.stdout)["data"]["idempotent_replay"])
        self.assertEqual(run(["uninstall", "--yes"] + options, self.home).returncode, 0)
        self.assertTrue(target.exists())

    def test_corrupt_receipt_is_preserved_and_refuses_mutation(self):
        options = ["--platform", "mac", "--json"]
        installed = json.loads(run(["install"] + options, self.home).stdout)["data"]["actions"][0]
        state = self.home / ".hypercapslock/installations.json"
        records = json.loads(state.read_text())
        records[next(iter(records))] = {}
        state.write_text(json.dumps(records))
        refusal = run(["uninstall", "--yes"] + options, self.home)
        self.assertEqual(json.loads(refusal.stdout)["error"]["code"], "invalid_state")
        self.assertEqual(json.loads(state.read_text()), records)
        self.assertTrue(Path(installed["target"]).exists())

    def test_keep_edits_archives_then_restores_or_removes(self):
        options = ["--platform", "windows", "--json"]
        first, second = [Path(a["target"]) for a in json.loads(
            run(["install", "--dry-run"] + options, self.home).stdout)["data"]["actions"]]
        first.parent.mkdir(parents=True)
        first.write_bytes(b"before")
        self.assertEqual(run(["install", "--replace-existing"] + options, self.home).returncode, 0)
        first.write_bytes(b"edited first")
        second.write_bytes(b"edited second")
        defaults = json.loads(run(["uninstall", "--dry-run"] + options, self.home).stdout)["data"]
        self.assertFalse(defaults["can_apply"])
        cmd = ["uninstall", "--keep-edits"] + options
        dry = json.loads(run(cmd + ["--dry-run"], self.home).stdout)["data"]
        self.assertTrue(dry["can_apply"])
        self.assertEqual([e["action"] for e in dry["targets"]], ["save_edits_and_restore", "save_edits_and_remove"])
        archives = [Path(e["saved_edits"]) for e in dry["targets"]]
        self.assertFalse(any(f.exists() for f in archives))
        self.assertNotEqual(run(cmd, self.home).returncode, 0)
        result = json.loads(run(cmd + ["--yes"], self.home).stdout)["data"]
        self.assertEqual(result["targets"], dry["targets"])
        self.assertEqual([f.read_bytes() for f in archives], [b"edited first", b"edited second"])
        self.assertEqual(first.read_bytes(), b"before")
        self.assertFalse(second.exists())
        self.assertEqual(run(cmd + ["--yes"], self.home).returncode, 0)
        self.assertEqual(archives[1].read_bytes(), b"edited second")

    def test_keep_edits_failure_preserves_source_backup_and_any_existing_archive(self):
        sys.path.insert(0, str(ROOT / "cli"))
        self.addCleanup(sys.path.remove, str(ROOT / "cli"))
        import hypercapslock_core as core
        with patch.dict(os.environ, HYPERCAPSLOCK_HOME=str(self.home)):
            target = self.home / core.PLATFORM_FILES["mac"][0][1]
            target.parent.mkdir(parents=True)
            target.write_bytes(b"original")
            backup = Path(core.install("mac", replace_existing=True)["actions"][0]["backup"])
            target.write_bytes(b"modified")
            item = core.uninstall("mac", dry_run=True, keep_edits=True)["targets"][0]
            saved = Path(item["saved_edits"])
            saved.parent.mkdir(parents=True)
            saved.write_bytes(b"unrelated")
            with self.assertRaises(core.CoreError):
                core.uninstall("mac", keep_edits=True)
            self.assertEqual(saved.read_bytes(), b"unrelated")
            saved.unlink()
            replace = os.replace
            for fail_at in (saved, target, core._history_path()):
                def fail_once(source, dest):
                    if dest == fail_at:
                        raise OSError("simulated publication failure")
                    return replace(source, dest)
                with patch.object(os, "replace", fail_once), self.assertRaises(OSError):
                    core.uninstall("mac", keep_edits=True)
                self.assertEqual(target.read_bytes(), b"modified")
                self.assertEqual(backup.read_bytes(), b"original")
                self.assertFalse(saved.exists())
            core.uninstall("mac", keep_edits=True)
            self.assertEqual(target.read_bytes(), b"original")
            self.assertEqual(saved.read_bytes(), b"modified")

    def test_doctor_detects_backup_damage_and_manual_restoration(self):
        options = ["--platform", "mac", "--json"]
        item = json.loads(run(["install", "--dry-run"] + options, self.home).stdout)["data"]["actions"][0]
        target = Path(item["target"])
        target.parent.mkdir(parents=True)
        for move_backup in (True, False):
            target.write_bytes(b"original settings")
            installed = json.loads(run(["install", "--replace-existing"] + options, self.home).stdout)["data"]
            backup = Path(installed["actions"][0]["backup"])
            if move_backup:
                moved = self.home / "saved-original"
                backup.rename(moved)
            else:
                backup.write_bytes(b"unexpected backup")
            diagnosis = json.loads(run(["doctor", "--json"], self.home).stdout)["data"]
            self.assertEqual(diagnosis["platforms"], ["mac"])
            self.assertTrue(diagnosis["config_files_ready"])
            self.assertFalse(diagnosis["ready"] or diagnosis["restoration_ready"])
            issue = next(i for i in diagnosis["issues"] if i["code"] == "restore_unavailable")
            self.assertEqual(issue["restoration"]["backup"], str(backup))
            self.assertIn(str(backup), issue["fix"])
            self.assertFalse(json.loads(run(["status", "--json"], self.home).stdout)["data"]
                             ["installed"]["mac"][0]["restoration"]["possible"])
            verify = json.loads(run(["verify"] + options, self.home).stdout)["error"]["details"]
            self.assertTrue(verify["deployment_ok"])
            self.assertFalse(verify["restoration_ok"])
            if move_backup:
                moved.replace(target)
            else:
                target.write_bytes(b"original settings")
            recovery = json.loads(run(["uninstall", "--dry-run"] + options, self.home).stdout)["data"]
            self.assertTrue(recovery["can_apply"])
            self.assertEqual(recovery["targets"][0]["action"], "already_restored")
            self.assertEqual(run(["uninstall", "--yes"] + options, self.home).returncode, 0)
            self.assertEqual(target.read_bytes(), b"original settings")
            if not move_backup:
                self.assertEqual(backup.read_bytes(), b"unexpected backup")
            self.assertFalse(json.loads(run(["status", "--json"], self.home).stdout)["data"]
                             ["installed"]["mac"][0]["managed"])

    def test_doctor_without_platform_uses_installations_then_host(self):
        sys.path.insert(0, str(ROOT / "cli"))
        self.addCleanup(sys.path.remove, str(ROOT / "cli"))
        import hypercapslock_core as core
        with patch.dict(os.environ, HYPERCAPSLOCK_HOME=str(self.home)), patch.object(sys, "platform", "win32"):
            self.assertEqual(core.doctor()["platforms"], ["windows"])
            core.install("mac")
            result = core.doctor()
            self.assertEqual(result["platforms"], ["mac"])
            self.assertTrue(result["ready"])
            self.assertFalse(core.doctor("windows")["ready"])
            core.install("windows")
            self.assertEqual(set(core.doctor()["platforms"]), {"mac", "windows"})

    def test_help(self):
        r=run(["--help"], self.home); self.assertEqual(r.returncode,0); self.assertIn("hypercapslock", r.stdout)

if __name__=="__main__": unittest.main()
