import json
import unittest
from pathlib import Path


class TestKarabinerTrigger(unittest.TestCase):
    def test_only_trigger_chords_receive_project_shortcuts(self):
        asset = Path(__file__).resolve().parents[1] / "mac/karabiner/hyper-capslock.json"
        rules = json.loads(asset.read_text(encoding="utf-8"))["rules"]
        guard = {"type": "expression_if", "expression": "hypercapslock_caps_held + hypercapslock_eisuu_held > 0"}
        triggers = {}
        for rule in rules:
            for manipulator in rule["manipulators"]:
                key = manipulator["from"]["key_code"]
                with self.subTest(rule=rule["description"], key=key):
                    if key in ("caps_lock", "japanese_eisuu"):
                        down, held = manipulator["to"]
                        up, = manipulator["to_after_key_up"]
                        name = "hypercapslock_caps_held" if key == "caps_lock" else "hypercapslock_eisuu_held"
                        self.assertEqual(down["set_variable"], {"name": name, "value": 1})
                        self.assertEqual(up["set_variable"], {"name": name, "value": 0})
                        triggers[key] = (down["set_variable"], up["set_variable"])
                        self.assertEqual(held["key_code"], "left_shift")
                        self.assertEqual(set(held["modifiers"]), {"left_command", "left_control", "left_option"})
                        self.assertEqual(manipulator["to_if_alone"], [{"key_code": "escape"}])
                    else:
                        self.assertIn(guard, manipulator["conditions"])
        self.assertEqual(set(triggers), {"caps_lock", "japanese_eisuu"})
        state = {}

        def press(key, down):
            operation = triggers[key][0 if down else 1]
            state[operation["name"]] = operation["value"]
            return sum(state.values()) > 0

        self.assertTrue(press("caps_lock", True))
        self.assertTrue(press("japanese_eisuu", True))
        self.assertTrue(press("caps_lock", False))
        self.assertFalse(press("japanese_eisuu", False))
        for key in triggers:
            self.assertTrue(press(key, True))  # Unplugging can lose the release.
            self.assertTrue(press(key, True))  # Press again on the reconnected keyboard.
            self.assertFalse(press(key, False))
