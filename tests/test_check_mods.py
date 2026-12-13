"""Tests for tools/check_mods.py: each loader rule, the image checks and main()."""
import contextlib
import io
import json
import sys
import tempfile
import unittest
import unittest.mock
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import check_mods  # noqa: E402

try:
    from PIL import Image
except ImportError:
    Image = None

GOOD = {"id": "cool_mod", "name": "Cool", "version": "1.0", "author": "a", "description": "d",
        "kind": "gameplay", "mod_api": 1, "tags": ["Weapons"], "entry": "main.gd"}


class CheckModsCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        check_mods.errors.clear()
        self.addCleanup(check_mods.errors.clear)

    def quiet(self, fn, *args):
        with contextlib.redirect_stdout(io.StringIO()):
            return fn(*args)

    def mod(self, folder="cool_mod", manifest=None, raw=None, files=("main.gd",)):
        d = self.tmp / folder
        d.mkdir(parents=True, exist_ok=True)
        text = raw if raw is not None else json.dumps(manifest if manifest is not None else GOOD)
        (d / "mod.json").write_bytes(text.encode("utf-8"))
        for rel in files:
            (d / rel).parent.mkdir(parents=True, exist_ok=True)
            (d / rel).write_bytes(b"x")
        return d

    def errors_for(self, folder="cool_mod", **changes):
        m = dict(GOOD, id=folder)
        for key, value in changes.items():
            if value is DROP:
                m.pop(key, None)
            else:
                m[key] = value
        check_mods.errors.clear()
        self.quiet(check_mods.check_manifest, self.mod(folder, m))
        return list(check_mods.errors)

    def assertRejected(self, words, **changes):
        errs = self.errors_for(**changes)
        self.assertTrue(any(words in e for e in errs), f"expected an error about {words!r}, got {errs}")

    def assertAccepted(self, **changes):
        self.assertEqual(self.errors_for(**changes), [])


DROP = object()


class ManifestRulesTest(CheckModsCase):
    def test_repo_manifests_pass(self):
        for folder in ("tm_graffiti", "tm_street_sweeper"):
            with self.subTest(mod=folder):
                self.quiet(check_mods.check_manifest, ROOT / folder)
                self.assertEqual(check_mods.errors, [])

    def test_good_manifest_passes(self):
        self.assertAccepted()

    def test_bad_ids_are_rejected(self):
        for bad in ("TM_x", "tm-x", "tm.x", "tm x", "a", "x" * 41, 5):
            with self.subTest(id=bad):
                self.assertRejected("is not 2-40 characters", id=bad)

    def test_missing_id_is_rejected(self):
        self.assertRejected("is not 2-40 characters", id=DROP)

    def test_id_length_boundaries_pass(self):
        for good in ("ab", "x" * 40):
            with self.subTest(id=good):
                self.assertEqual(self.errors_for(folder=good), [])

    def test_id_differing_from_folder_is_rejected(self):
        errs = self.errors_for(folder="cool_mod", id="other_mod")
        self.assertTrue(any("differs from the folder name" in e for e in errs), errs)

    def test_text_fields_over_the_limit_are_rejected(self):
        for key, limit in (("name", 64), ("version", 32), ("author", 64), ("description", 2000)):
            with self.subTest(field=key):
                self.assertRejected(f"{key} must be text", **{key: "x" * (limit + 1)})
                self.assertAccepted(**{key: "x" * limit})

    def test_text_field_that_is_not_text_is_rejected(self):
        self.assertRejected("name must be text", name=7)

    def test_unknown_kind_is_rejected(self):
        self.assertRejected("is not client or gameplay", kind="server")

    def test_missing_kind_counts_as_client(self):
        self.quiet(check_mods.check_manifest,
                   self.mod(manifest={k: v for k, v in GOOD.items() if k != "kind"},
                            files=("main.gd", "replace/scenes/x.tscn")))
        self.assertTrue(any("makes it gameplay" in e for e in check_mods.errors), check_mods.errors)

    def test_mod_api_must_be_the_integer_1(self):
        for bad in ("1", True, 2, 1.0):
            with self.subTest(mod_api=bad):
                self.assertRejected("mod_api must be the integer 1", mod_api=bad)
        self.assertRejected("mod_api must be the integer 1", mod_api=DROP)

    def test_unknown_tag_is_rejected(self):
        self.assertRejected("is not an allowed Workshop tag", tags=["Visual"])

    def test_every_allowed_tag_passes(self):
        self.assertAccepted(tags=sorted(check_mods.TAGS))

    def test_tags_that_are_not_a_list_of_text_are_one_clear_error(self):
        # Regression for #10: null crashed, a string was checked letter by letter.
        for bad in (None, "Visuals", ["Weapons", 3]):
            with self.subTest(tags=bad):
                errs = self.errors_for(tags=bad)
                self.assertEqual(errs, ["cool_mod: tags must be a list of text"])

    def test_missing_entry_file_is_rejected(self):
        self.assertRejected("does not exist in the mod folder", entry="nope.gd")

    def test_entry_in_a_subfolder_passes(self):
        self.mod(files=("main.gd", "scripts/entry.gd"))
        self.assertAccepted(entry="scripts/entry.gd")

    def test_entry_outside_the_mod_folder_is_rejected(self):
        # Regression for #10: a file that exists outside the mod used to pass.
        (self.tmp / "outside.gd").write_bytes(b"x")
        for bad in ("../outside.gd", str(self.tmp / "outside.gd"), "scripts/../../outside.gd"):
            with self.subTest(entry=bad):
                self.assertRejected("is outside the mod folder", entry=bad)

    def test_entry_that_is_not_text_is_one_clear_error(self):
        # Regression for #10: a number crashed with a TypeError.
        self.assertEqual(self.errors_for(entry=5), ["cool_mod: entry must be text"])

    def test_client_mod_replacing_game_scripts_or_resources_is_rejected(self):
        # One folder per file, so each case holds only that one replacement.
        for i, rel in enumerate(("replace/scripts/a.gd", "replace/scenes/b.tscn", "replace/res/c.tres",
                                 "replace/res/C.TRES", "replace/d.res")):
            with self.subTest(file=rel):
                check_mods.errors.clear()
                folder = f"client_{i}"
                m = dict(GOOD, id=folder, kind="client")
                self.quiet(check_mods.check_manifest, self.mod(folder, manifest=m, files=("main.gd", rel)))
                self.assertTrue(any("makes it gameplay" in e for e in check_mods.errors), check_mods.errors)

    def test_gameplay_mod_may_replace_scripts(self):
        self.quiet(check_mods.check_manifest, self.mod(files=("main.gd", "replace/scripts/a.gd")))
        self.assertEqual(check_mods.errors, [])

    def test_client_mod_replacing_images_passes(self):
        m = dict(GOOD, kind="client")
        self.quiet(check_mods.check_manifest, self.mod(manifest=m, files=("main.gd", "replace/a/b.png")))
        self.assertEqual(check_mods.errors, [])

    def test_invalid_json_is_rejected(self):
        self.quiet(check_mods.check_manifest, self.mod(raw="{not json"))
        self.assertTrue(any("does not parse" in e for e in check_mods.errors), check_mods.errors)

    def test_json_that_is_not_an_object_is_rejected(self):
        self.quiet(check_mods.check_manifest, self.mod(raw="[1, 2]"))
        self.assertTrue(any("is not a JSON object" in e for e in check_mods.errors), check_mods.errors)

    def test_manifest_over_64_kb_is_rejected(self):
        big = json.dumps(dict(GOOD, padding="x" * (64 * 1024)))
        self.quiet(check_mods.check_manifest, self.mod(raw=big))
        self.assertTrue(any("over 64 KB" in e for e in check_mods.errors), check_mods.errors)


@unittest.skipUnless(Image, "Pillow is not installed")
class GraffitiTest(CheckModsCase):
    def check_image(self, size, mode):
        path = self.tmp / "tuffd.png"
        Image.new(mode, size).save(path)
        with unittest.mock.patch.object(check_mods, "GRAFFITI", path):
            self.quiet(check_mods.check_graffiti)
        return list(check_mods.errors)

    def test_wrong_size_is_rejected(self):
        errs = self.check_image((512, 512), "RGBA")
        self.assertTrue(any("must be (1024, 1024) RGBA" in e for e in errs), errs)

    def test_wrong_mode_is_rejected(self):
        errs = self.check_image((1024, 1024), "RGB")
        self.assertTrue(any("must be (1024, 1024) RGBA" in e for e in errs), errs)

    def test_image_that_differs_from_the_script_output_is_rejected(self):
        # Right size and mode, but not what make_tag.py draws.
        errs = self.check_image((1024, 1024), "RGBA")
        if not errs and not Path("C:/Windows/Fonts/impact.ttf").is_file():
            self.skipTest("the Impact font is not installed, so make_tag.py cannot rebuild the image")
        self.assertTrue(any("differs from the committed" in e for e in errs), errs)


class MainTest(CheckModsCase):
    def run_main(self):
        with unittest.mock.patch.object(check_mods, "ROOT", self.tmp), \
                unittest.mock.patch.object(check_mods, "check_graffiti", lambda: None), \
                unittest.mock.patch.object(check_mods, "check_gdscript", lambda scripts: None):
            return self.quiet(check_mods.main)

    def test_main_returns_0_when_everything_passes(self):
        self.mod()
        self.assertEqual(self.run_main(), 0)

    def test_main_returns_1_when_a_check_fails(self):
        self.mod()
        self.mod("bad_mod", dict(GOOD, id="bad_mod", tags=["Nope"]))
        self.assertEqual(self.run_main(), 1)

    def test_main_returns_1_when_there_are_no_mods(self):
        self.assertEqual(self.run_main(), 1)


if __name__ == "__main__":
    unittest.main()
