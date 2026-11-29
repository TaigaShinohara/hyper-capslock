import json, os, subprocess, sys, tempfile, unittest
from pathlib import Path
from unittest.mock import patch
ROOT = Path(__file__).resolve().parent.parent
CLI = [sys.executable, str(ROOT/"cli"/"hypercapslock.py")]

def run(args, home):
    env = dict(os.environ, HYPERCAPSLOCK_HOME=str(home))
    r = subprocess.run(CLI+args, capture_output=True, encoding="utf-8", env=env)
    return r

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
                core.install("windows", idempotency_key="rollback")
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

    def test_help(self):
        r=run(["--help"], self.home); self.assertEqual(r.returncode,0); self.assertIn("hypercapslock", r.stdout)

if __name__=="__main__": unittest.main()
