"""Tests for tools/package.py, run against throwaway git repos."""
import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import unittest.mock
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
import package  # noqa: E402


def git(root, *args):
    subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                    "-c", "commit.gpgsign=false", *args],
                   cwd=root, check=True, capture_output=True)


class PackageTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        git(self.root, "init", "-q")
        for name, value in (("ROOT", self.root), ("DIST", self.root / "dist")):
            patcher = unittest.mock.patch.object(package, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def add_mod(self, folder, manifest=None, files=None, commit=True):
        d = self.root / folder
        d.mkdir(parents=True, exist_ok=True)
        if manifest is not False:
            m = {"id": folder, "version": "2.1"} if manifest is None else manifest
            (d / "mod.json").write_bytes(json.dumps(m).encode("utf-8"))
        for rel, text in (files or {"main.gd": "extends Node\n"}).items():
            p = d / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(text.encode("utf-8"))
        if commit:
            git(self.root, "add", "--", folder)
            git(self.root, "commit", "-q", "-m", f"add {folder}")
        return d

    def build(self, folder):
        with contextlib.redirect_stdout(io.StringIO()):
            return package.package(self.root / folder)

    def run_main(self):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = package.main()
        return code, err.getvalue()

    def test_clean_mod_builds_zip_named_by_id_and_version(self):
        self.add_mod("cool_mod", files={"main.gd": "extends Node\n", "replace/a/b.png": "png"})
        self.assertIsNone(self.build("cool_mod"))
        z = self.root / "dist/cool_mod-2.1.zip"
        self.assertTrue(z.is_file())
        names = zipfile.ZipFile(z).namelist()
        self.assertEqual(sorted(names), ["cool_mod/main.gd", "cool_mod/mod.json", "cool_mod/replace/a/b.png"])

    def test_zip_holds_file_contents(self):
        self.add_mod("cool_mod", files={"main.gd": "extends Node\n# hello\n"})
        self.build("cool_mod")
        data = zipfile.ZipFile(self.root / "dist/cool_mod-2.1.zip").read("cool_mod/main.gd")
        self.assertEqual(data, b"extends Node\n# hello\n")

    def test_zip_holds_committed_bytes_whatever_the_checkout_line_endings(self):
        # Regression for #11: with core.autocrlf=true the working tree has CRLF,
        # and the zip used to copy it.
        self.add_mod("cool_mod", files={"main.gd": "extends Node\n# hello\n"})
        git(self.root, "config", "core.autocrlf", "true")
        (self.root / "cool_mod/main.gd").unlink()
        git(self.root, "checkout", "--", "cool_mod/main.gd")
        self.assertIn(b"\r\n", (self.root / "cool_mod/main.gd").read_bytes(), "checkout did not produce CRLF")
        self.assertIsNone(self.build("cool_mod"))
        data = zipfile.ZipFile(self.root / "dist/cool_mod-2.1.zip").read("cool_mod/main.gd")
        self.assertEqual(data, b"extends Node\n# hello\n")

    def test_missing_version_defaults_to_1_0(self):
        self.add_mod("cool_mod", manifest={"id": "cool_mod"})
        self.assertIsNone(self.build("cool_mod"))
        self.assertTrue((self.root / "dist/cool_mod-1.0.zip").is_file())

    def test_two_builds_of_one_commit_are_byte_identical(self):
        # The zip must not depend on file times or on when it is built.
        d = self.add_mod("cool_mod")
        zip_path = self.root / "dist/cool_mod-2.1.zip"
        os.utime(d / "main.gd", (978307200, 978307200))  # 2001-01-01
        with unittest.mock.patch("time.time", return_value=978307200.0), \
                unittest.mock.patch("time.localtime", return_value=time.gmtime(978307200)):
            self.build("cool_mod")
        first = zip_path.read_bytes()
        zip_path.unlink()
        os.utime(d / "main.gd", (1893456000, 1893456000))  # 2030-01-01
        with unittest.mock.patch("time.time", return_value=1893456000.0), \
                unittest.mock.patch("time.localtime", return_value=time.gmtime(1893456000)):
            self.build("cool_mod")
        self.assertEqual(first, zip_path.read_bytes())

    def test_untracked_file_is_refused(self):
        d = self.add_mod("cool_mod")
        (d / "stray.txt").write_text("x")
        self.assertIn("uncommitted", self.build("cool_mod"))
        self.assertFalse((self.root / "dist").exists())

    def test_modified_tracked_file_is_refused(self):
        d = self.add_mod("cool_mod")
        (d / "main.gd").write_text("extends Node\n# edited\n")
        self.assertIn("uncommitted", self.build("cool_mod"))

    def test_forbidden_files_are_refused(self):
        # Windows file names are case-insensitive, so upper case must be caught too.
        for i, rel in enumerate(("project.godot", "override.cfg", "OVERRIDE.CFG", "sub/Project.Godot",
                                 "bin/X.DLL", "native.gdextension", "lib/a.so", "tool.exe")):
            with self.subTest(file=rel):
                folder = f"mod_{i}"
                self.add_mod(folder, files={rel: "x"})
                err = self.build(folder)
                self.assertIsNotNone(err)
                self.assertIn(f"{folder}/{rel}", err)

    def test_id_differing_from_folder_is_refused(self):
        self.add_mod("cool_mod", manifest={"id": "other_mod", "version": "1"})
        self.assertIn("differs from the folder name", self.build("cool_mod"))

    def test_untracked_manifest_is_refused(self):
        d = self.add_mod("cool_mod", manifest=False)
        (d / "mod.json").write_text(json.dumps({"id": "cool_mod"}))
        self.assertIn("not tracked", self.build("cool_mod"))

    def test_main_builds_good_mods_and_fails_on_a_bad_one(self):
        self.add_mod("good_mod")
        self.add_mod("bad_mod", files={"project.godot": "x"})
        code, err = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("bad_mod", err)
        self.assertTrue((self.root / "dist/good_mod-2.1.zip").is_file())
        self.assertFalse((self.root / "dist/bad_mod-2.1.zip").exists())

    def test_main_returns_0_when_all_mods_build(self):
        self.add_mod("good_mod")
        self.add_mod("other_mod")
        code, err = self.run_main()
        self.assertEqual((code, err), (0, ""))


if __name__ == "__main__":
    unittest.main()
