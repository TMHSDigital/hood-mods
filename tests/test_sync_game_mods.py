"""Tests for tools/sync_game_mods.py, run against throwaway git repos and mods folders."""
import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import unittest.mock
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import sync_game_mods as sync  # noqa: E402


def git(root, *args):
    subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                    "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", *args],
                   cwd=root, check=True, capture_output=True)


class RepoCase(unittest.TestCase):
    """A throwaway repo with two mods, and an empty mods folder."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.root = self.base / "repo"
        self.root.mkdir()
        self.mods = self.base / "mods"
        self.mods.mkdir()
        git(self.root, "init", "-q", "-b", "main")
        self.add_mod("alpha", files={"main.gd": "extends Node\n"})
        self.add_mod("beta", files={"replace/assets/x.png": "png"})
        (self.root / "tools").mkdir()
        (self.root / "tools" / "notes.txt").write_text("not a mod")
        self.commit("tools")

    def commit(self, *paths, message="change"):
        git(self.root, "add", "-A", "--", *(paths or ["."]))
        git(self.root, "commit", "-q", "-m", message)

    def add_mod(self, folder, manifest=None, files=None, commit=True):
        d = self.root / folder
        d.mkdir(parents=True, exist_ok=True)
        m = {"id": folder, "version": "1.0.0", "mod_api": 1} if manifest is None else manifest
        (d / "mod.json").write_text(json.dumps(m), encoding="utf-8")
        for rel, text in (files or {}).items():
            p = d / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text, encoding="utf-8")
        if commit:
            self.commit(folder, message=f"add {folder}")

    def run_sync(self, dry_run=False):
        lines = []
        problems = sync.sync(self.root, self.mods, dry_run=dry_run, log=lines.append)
        return problems, "\n".join(lines)

    def installed(self):
        return sorted(p.relative_to(self.mods).as_posix()
                      for p in self.mods.rglob("*") if p.is_file())

    def state(self):
        return json.loads((self.root / ".git" / sync.STATE_FILE).read_text(encoding="utf-8"))


class SyncTest(RepoCase):
    # Installing and keeping current

    def test_installs_every_committed_mod_under_its_id(self):
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertEqual(self.installed(), ["alpha/main.gd", "alpha/mod.json",
                                            "beta/mod.json", "beta/replace/assets/x.png"])
        self.assertEqual((self.mods / "alpha" / "main.gd").read_text(), "extends Node\n")
        self.assertEqual(sorted(self.state()["mods_dirs"][os.path.normcase(str(self.mods))]),
                         ["alpha", "beta"])

    def test_second_run_changes_nothing(self):
        self.run_sync()
        problems, out = self.run_sync()
        self.assertEqual(problems, 0)
        self.assertIn("2 already up to date, 0 changed", out)

    def test_updates_a_mod_when_its_commit_changes(self):
        self.run_sync()
        (self.root / "alpha" / "main.gd").write_text("extends Node\n# v2\n")
        (self.root / "alpha" / "extra.gd").write_text("extends Node\n")
        self.commit("alpha")
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("update alpha", out)
        self.assertEqual((self.mods / "alpha" / "main.gd").read_text(), "extends Node\n# v2\n")
        self.assertTrue((self.mods / "alpha" / "extra.gd").exists())

    def test_drops_files_deleted_from_a_mod(self):
        self.run_sync()
        (self.root / "alpha" / "main.gd").unlink()
        self.commit("alpha")
        self.run_sync()
        self.assertEqual(self.installed(), ["alpha/mod.json", "beta/mod.json",
                                            "beta/replace/assets/x.png"])

    def test_removes_a_mod_that_left_the_repo(self):
        self.run_sync()
        shutil.rmtree(self.root / "beta")
        self.commit()
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("remove beta", out)
        self.assertFalse((self.mods / "beta").exists())
        self.assertEqual(sorted(self.state()["mods_dirs"][os.path.normcase(str(self.mods))]),
                         ["alpha"])

    def test_installs_the_committed_version_not_uncommitted_edits(self):
        (self.root / "alpha" / "main.gd").write_text("half finished")
        (self.root / "alpha" / "scratch.gd").write_text("untracked")
        problems, out = self.run_sync()
        self.assertEqual((self.mods / "alpha" / "main.gd").read_text(), "extends Node\n")
        self.assertFalse((self.mods / "alpha" / "scratch.gd").exists())
        self.assertIn("alpha has uncommitted changes", out)

    def test_leaves_no_staging_folders(self):
        self.run_sync()
        (self.root / "alpha" / "main.gd").write_text("extends Node\n# v2\n")
        self.commit("alpha")
        self.run_sync()
        self.assertEqual(sorted(p.name for p in self.mods.iterdir()), ["alpha", "beta"])

    # Leaving other things alone

    def test_dry_run_changes_nothing(self):
        problems, out = self.run_sync(dry_run=True)
        self.assertEqual(problems, 0)
        self.assertIn("would install alpha", out)
        self.assertEqual(list(self.mods.iterdir()), [])
        self.assertFalse((self.root / ".git" / sync.STATE_FILE).exists())

    def test_leaves_a_hand_edited_copy_alone(self):
        self.run_sync()
        (self.mods / "alpha" / "main.gd").write_text("my tweak")
        (self.root / "alpha" / "main.gd").write_text("extends Node\n# v2\n")
        self.commit("alpha")
        problems, out = self.run_sync()
        self.assertEqual(problems, 1)
        self.assertIn("alpha", out)
        self.assertEqual((self.mods / "alpha" / "main.gd").read_text(), "my tweak")

    def test_keeps_a_hand_edited_copy_of_a_removed_mod(self):
        self.run_sync()
        (self.mods / "beta" / "notes.txt").write_text("mine")
        shutil.rmtree(self.root / "beta")
        self.commit()
        _, out = self.run_sync()
        self.assertIn("keep beta", out)
        self.assertTrue((self.mods / "beta" / "notes.txt").exists())
        # No longer managed: later runs leave it alone without asking again.
        _, out = self.run_sync()
        self.assertNotIn("beta", out)
        self.assertTrue((self.mods / "beta").exists())

    def test_never_touches_folders_it_did_not_install(self):
        other = self.mods / "someone_elses_mod"
        other.mkdir()
        (other / "mod.json").write_text("{}")
        clash = self.mods / "alpha"
        clash.mkdir()
        (clash / "mod.json").write_text('{"id": "alpha", "version": "0.1"}')
        problems, out = self.run_sync()
        self.assertEqual(problems, 1)
        self.assertIn("was not installed by this script", out)
        self.assertEqual((clash / "mod.json").read_text(), '{"id": "alpha", "version": "0.1"}')
        self.assertEqual((other / "mod.json").read_text(), "{}")
        self.assertTrue((self.mods / "beta" / "mod.json").exists())
        # Removing a mod from the repo never removes a folder it did not install.
        shutil.rmtree(self.root / "alpha")
        self.commit()
        self.run_sync()
        self.assertTrue(clash.exists())

    def test_adopts_a_folder_that_already_matches(self):
        shutil.copytree(self.root / "alpha", self.mods / "alpha")
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("adopt alpha", out)
        shutil.rmtree(self.root / "alpha")
        self.commit()
        self.run_sync()
        self.assertFalse((self.mods / "alpha").exists())

    # What the game writes when it publishes a mod to the Steam Workshop

    def publish(self, mod_id, workshop_id=3857512841, tags=("UI", "Visuals")):
        """Rewrites the installed mod.json the way HOOD does when publishing."""
        path = self.mods / mod_id / "mod.json"
        m = json.loads(path.read_text(encoding="utf-8"))
        m.update(mod_api=1.0, workshop_id=workshop_id, tags=list(tags))
        path.write_text(json.dumps(m, indent="\t", sort_keys=True), encoding="utf-8")
        return path.read_bytes()

    def set_manifest(self, folder, **fields):
        path = self.root / folder / "mod.json"
        m = json.loads(path.read_text(encoding="utf-8"))
        m.update(fields)
        path.write_text(json.dumps(m), encoding="utf-8")
        self.commit(folder)

    def installed_manifest(self, mod_id):
        return json.loads((self.mods / mod_id / "mod.json").read_text(encoding="utf-8"))

    def test_a_published_copy_still_matches(self):
        self.run_sync()
        published = self.publish("alpha")
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("2 already up to date, 0 changed", out)
        self.assertIn("alpha: the installed mod.json has workshop_id 3857512841, kept; "
                      "add it to the repo", out)
        self.assertEqual((self.mods / "alpha" / "mod.json").read_bytes(), published)

    def test_an_update_keeps_the_workshop_id_and_tags_the_game_wrote(self):
        self.run_sync()
        self.publish("alpha")
        (self.root / "alpha" / "main.gd").write_text("extends Node\n# v2\n")
        self.set_manifest("alpha", version="1.0.1")
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("update alpha", out)
        self.assertEqual((self.mods / "alpha" / "main.gd").read_text(), "extends Node\n# v2\n")
        m = self.installed_manifest("alpha")
        self.assertEqual((m["version"], m["workshop_id"], m["tags"]),
                         ("1.0.1", 3857512841, ["UI", "Visuals"]))
        # Later runs see it as current.
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("0 changed", out)

    def test_a_copy_matches_again_once_the_repo_has_the_workshop_id(self):
        self.run_sync()
        self.publish("alpha", workshop_id=3857512702.0)
        self.set_manifest("alpha", version="1.0.1", workshop_id=3857512702, tags=["UI", "Visuals"])
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("update alpha", out)
        self.assertNotIn("note: alpha", out)
        self.assertEqual((self.mods / "alpha" / "mod.json").read_bytes(),
                         (self.root / "alpha" / "mod.json").read_bytes())

    def test_the_repo_never_overwrites_an_installed_workshop_id(self):
        self.run_sync()
        self.publish("alpha", workshop_id=111)
        self.set_manifest("alpha", version="1.0.1", workshop_id=222)
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("workshop_id 111, kept; the repo has 222", out)
        m = self.installed_manifest("alpha")
        self.assertEqual((m["version"], m["workshop_id"]), ("1.0.1", 111))

    def test_tags_changed_in_the_repo_still_land(self):
        self.run_sync()
        self.set_manifest("alpha", tags=["UI"])
        self.run_sync()
        self.publish("alpha", tags=["UI"])
        self.set_manifest("alpha", version="1.0.1", tags=["Audio"])
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        m = self.installed_manifest("alpha")
        self.assertEqual((m["tags"], m["workshop_id"]), (["Audio"], 3857512841))

    def test_other_manifest_edits_still_count_as_hand_edits(self):
        self.run_sync()
        self.publish("alpha")
        path = self.mods / "alpha" / "mod.json"
        m = json.loads(path.read_text(encoding="utf-8"))
        m["name"] = "My Alpha"
        path.write_text(json.dumps(m), encoding="utf-8")
        self.set_manifest("alpha", version="1.0.1")
        problems, out = self.run_sync()
        self.assertEqual(problems, 1)
        self.assertIn("changed by hand", out)
        self.assertEqual(self.installed_manifest("alpha")["name"], "My Alpha")

    def test_never_removes_a_published_mod(self):
        self.run_sync()
        self.publish("beta")
        shutil.rmtree(self.root / "beta")
        self.commit()
        problems, out = self.run_sync()
        self.assertEqual(problems, 0, out)
        self.assertIn("keep beta", out)
        self.assertIn("workshop_id", out)
        self.assertTrue((self.mods / "beta" / "mod.json").exists())

    def test_never_follows_or_replaces_a_link(self):
        real = self.base / "elsewhere"
        real.mkdir()
        (real / "keep.txt").write_text("keep")
        try:
            os.symlink(real, self.mods / "alpha", target_is_directory=True)
        except (OSError, NotImplementedError):
            self.skipTest("cannot make symlinks here")
        problems, out = self.run_sync()
        self.assertEqual(problems, 1)
        self.assertIn("link or junction", out)
        self.assertEqual(sorted(p.name for p in real.iterdir()), ["keep.txt"])

    def test_skips_mods_the_game_would_refuse(self):
        self.add_mod("wrong_name", manifest={"id": "something_else"})
        self.add_mod("native", files={"lib.dll": "x"})
        self.add_mod("broken", manifest={"id": "Bad Id!"})
        problems, out = self.run_sync()
        self.assertEqual(problems, 3, out)
        self.assertEqual(sorted(p.name for p in self.mods.iterdir()), ["alpha", "beta"])

    def test_ignores_folders_without_a_manifest(self):
        self.run_sync()
        self.assertFalse((self.mods / "tools").exists())


class MainTest(RepoCase):
    """The command line: mods folder choice and the git hook guards."""

    def run_main(self, *argv, root=None, env=None):
        out = io.StringIO()
        with unittest.mock.patch.object(sync, "ROOT", root or self.root), \
                unittest.mock.patch.dict(os.environ, env or {}), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = sync.main(list(argv))
        return code, out.getvalue()

    def test_mods_folder_from_flag_and_env(self):
        code, out = self.run_main("--mods-dir", str(self.mods))
        self.assertEqual(code, 0, out)
        self.assertTrue((self.mods / "alpha").is_dir())
        other = self.base / "other_mods"
        other.mkdir()
        code, out = self.run_main(env={"HOOD_MODS_DIR": str(other)})
        self.assertEqual(code, 0, out)
        self.assertTrue((other / "alpha").is_dir())

    def test_default_mods_folder_is_under_appdata(self):
        with unittest.mock.patch.dict(os.environ, {"APPDATA": "C:/AppData"}):
            os.environ.pop("HOOD_MODS_DIR", None)
            self.assertEqual(sync.default_mods_dir(),
                             Path("C:/AppData", "Godot", "app_userdata", "HOOD", "mods"))

    def test_missing_mods_folder_is_an_error_by_hand(self):
        code, out = self.run_main("--mods-dir", str(self.base / "nope"))
        self.assertEqual(code, 1)
        self.assertIn("no mods folder", out)

    def test_hook_does_nothing_unless_this_checkout_is_named(self):
        code, out = self.run_main("--from-hook", env={"HOOD_MODS_DIR": str(self.mods)})
        self.assertEqual(code, 0)
        self.assertIn("skipped", out)
        self.assertEqual(list(self.mods.iterdir()), [])

    def test_hook_syncs_the_named_checkout_on_main(self):
        git(self.root, "config", sync.CHECKOUT_KEY, str(self.root))
        code, out = self.run_main("--from-hook", env={"HOOD_MODS_DIR": str(self.mods)})
        self.assertEqual(code, 0, out)
        self.assertTrue((self.mods / "alpha").is_dir())

    def test_hook_skips_other_branches(self):
        git(self.root, "config", sync.CHECKOUT_KEY, str(self.root))
        git(self.root, "checkout", "-q", "-b", "feature")
        code, out = self.run_main("--from-hook", env={"HOOD_MODS_DIR": str(self.mods)})
        self.assertIn("not main", out)
        self.assertEqual(list(self.mods.iterdir()), [])

    def test_never_syncs_from_a_linked_worktree(self):
        git(self.root, "config", sync.CHECKOUT_KEY, str(self.root))
        tree = self.base / "wt"
        git(self.root, "worktree", "add", "-q", "-b", "mission", str(tree))
        for argv in (("--from-hook",), ()):
            code, out = self.run_main(*argv, root=tree, env={"HOOD_MODS_DIR": str(self.mods)})
            self.assertEqual(code, 0)
            self.assertIn("linked worktree", out)
        self.assertEqual(list(self.mods.iterdir()), [])


class HooksTest(unittest.TestCase):
    def test_hooks_run_the_sync(self):
        hooks = Path(__file__).resolve().parent.parent / ".githooks"
        for name in ("post-commit", "post-merge", "post-checkout"):
            text = (hooks / name).read_text(encoding="utf-8")
            self.assertTrue(text.startswith("#!/bin/sh\n"), name)
            self.assertIn("sync-game-mods", text, name)
        self.assertIn("--from-hook", (hooks / "sync-game-mods").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
