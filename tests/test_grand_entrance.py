"""Runs the headless Godot tests for grand_entrance/main.gd.

Needs Godot 4 on PATH as `godot` (or set GODOT to its path); skipped otherwise.
Each Godot case is reported as its own subtest. Godot runs headless with the
dummy audio driver, so no window opens and no sound plays.
"""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUNNER = ROOT / "tests/godot/grand_entrance_runner.gd"
GODOT = os.environ.get("GODOT") or shutil.which("godot")


@unittest.skipUnless(GODOT, "godot is not on PATH (set GODOT to run these tests)")
class GrandEntranceTest(unittest.TestCase):
    def test_shot_handover_skip_restore_and_card(self):
        # A unique project name gives each run its own user:// folder, so runs
        # never share the settings file; the folder is removed afterwards.
        name = f"hood_mods_test_{uuid.uuid4().hex[:12]}"
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "project.godot").write_text(
                f'config_version=5\n[application]\nconfig/name="{name}"\n')
            shutil.copy(ROOT / "grand_entrance/main.gd", Path(tmp, "main.gd"))
            shutil.copy(RUNNER, Path(tmp, "runner.gd"))
            run = subprocess.run([GODOT, "--headless", "--audio-driver", "Dummy",
                                  "--path", tmp, "-s", "runner.gd"],
                                 capture_output=True, text=True, timeout=900)
        user_dir = re.search(r"^USERDIR (.+)$", run.stdout, re.M)
        if user_dir and name in user_dir.group(1):
            shutil.rmtree(user_dir.group(1).strip(), ignore_errors=True)
        out = run.stdout + run.stderr
        cases = re.findall(r"^(PASS|FAIL) (.*)$", run.stdout, re.M)
        self.assertTrue(cases, "the Godot runner reported no cases:\n" + out)
        for status, text in cases:
            with self.subTest(case=text.split(":")[0]):
                self.assertEqual(status, "PASS", text)
        self.assertIn("DONE 0", run.stdout, out)
        self.assertNotIn("SCRIPT ERROR", out, out)
        self.assertNotIn("ERROR:", out, out)
        self.assertEqual(run.returncode, 0, out)


if __name__ == "__main__":
    unittest.main()
