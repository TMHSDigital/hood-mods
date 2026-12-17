"""Tests for tools/check_mods.py: each loader rule, the image checks and main()."""
import contextlib
import io
import json
import subprocess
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
        for folder in ("drip_graffiti", "chrome_graffiti", "neon_graffiti", "street_sweeper"):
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

    def test_workshop_id_must_be_a_whole_number_above_0(self):
        self.assertAccepted(workshop_id=3857512841)
        for bad in (3857512841.0, "3857512841", 0, -5, True, None):
            with self.subTest(workshop_id=bad):
                self.assertRejected("workshop_id must be a whole number above 0", workshop_id=bad)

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


FONT = Path("C:/Windows/Fonts/impact.ttf")
CLASSIC = ROOT / "drip_graffiti/replace/assets/Community/Graffiti/tuffd.png"
CHROME = ROOT / "chrome_graffiti/replace/assets/Community/Graffiti/tuffd.png"
NEON = ROOT / "neon_graffiti/replace/assets/Community/Graffiti/tuffd.png"


@unittest.skipUnless(Image, "Pillow is not installed")
class TagImageTest(CheckModsCase):
    def image_errors(self, path, style="classic"):
        check_mods.errors.clear()
        self.quiet(check_mods.check_tag_image, path, style)
        return list(check_mods.errors)

    def blank(self, size, mode):
        path = self.tmp / "tuffd.png"
        Image.new(mode, size).save(path)
        return path

    def test_wrong_size_is_rejected(self):
        errs = self.image_errors(self.blank((512, 512), "RGBA"))
        self.assertTrue(any("must be (1024, 1024) RGBA" in e for e in errs), errs)

    def test_wrong_mode_is_rejected(self):
        errs = self.image_errors(self.blank((1024, 1024), "RGB"))
        self.assertTrue(any("must be (1024, 1024) RGBA" in e for e in errs), errs)

    @unittest.skipUnless(FONT.is_file(), "the Impact font is not installed")
    def test_committed_images_match_their_styles(self):
        self.assertEqual(self.image_errors(CLASSIC, "classic"), [])
        self.assertEqual(self.image_errors(CHROME, "chrome"), [])
        self.assertEqual(self.image_errors(NEON, "neon"), [])

    @unittest.skipUnless(FONT.is_file(), "the Impact font is not installed")
    def test_image_checked_against_the_wrong_style_is_rejected(self):
        errs = self.image_errors(CHROME, "classic")
        self.assertTrue(any("differs from make_tag.py --style classic" in e for e in errs), errs)
        errs = self.image_errors(NEON, "chrome")
        self.assertTrue(any("differs from make_tag.py --style chrome" in e for e in errs), errs)

    @unittest.skipUnless(FONT.is_file(), "the Impact font is not installed")
    def test_recoloured_image_with_the_same_shape_is_rejected(self):
        # Regression: comparing with ImageChops.difference().getbbox() only looks
        # at alpha, so an image with the right shape but other colours passed.
        img = Image.open(CLASSIC).convert("RGBA")
        r, g, b, a = img.split()
        path = self.tmp / "tuffd.png"
        Image.merge("RGBA", (b, g, r, a)).save(path)  # swap red and blue
        errs = self.image_errors(path, "classic")
        self.assertTrue(any("differs from make_tag.py --style classic" in e for e in errs), errs)

    @unittest.skipUnless(FONT.is_file(), "the Impact font is not installed")
    def test_one_changed_pixel_is_rejected(self):
        img = Image.open(CLASSIC).convert("RGBA")
        x, y = 512, 450  # inside the letters, fully opaque
        r, g, b, a = img.getpixel((x, y))
        img.putpixel((x, y), ((r + 1) % 256, g, b, a))
        path = self.tmp / "tuffd.png"
        img.save(path)
        self.assertNotEqual(self.image_errors(path, "classic"), [])


@unittest.skipUnless(Image, "Pillow is not installed")
class GraffitiStylesTest(CheckModsCase):
    """check_graffiti() pairs every mod's graffiti image with a style."""

    def setUp(self):
        super().setUp()
        patcher = unittest.mock.patch.object(check_mods, "ROOT", self.tmp)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.checked = []
        patcher = unittest.mock.patch.object(check_mods, "check_tag_image",
                                             lambda path, style: self.checked.append((path.parts[-6], style)))
        patcher.start()
        self.addCleanup(patcher.stop)

    def graffiti_mod(self, folder):
        d = self.tmp / folder / check_mods.GRAFFITI_DIR
        d.mkdir(parents=True)
        Image.new("RGBA", (4, 4)).save(d / "tuffd.png")

    def styles(self, mapping):
        (self.tmp / "tools").mkdir(exist_ok=True)
        (self.tmp / "tools/graffiti_styles.json").write_text(json.dumps(mapping))

    def run_check(self):
        check_mods.errors.clear()
        self.quiet(check_mods.check_graffiti)
        return list(check_mods.errors)

    def test_each_mod_image_is_checked_with_its_style(self):
        self.graffiti_mod("tag_a")
        self.graffiti_mod("tag_b")
        self.styles({"tag_a": "classic", "tag_b": "chrome"})
        self.assertEqual(self.run_check(), [])
        self.assertEqual(sorted(self.checked), [("tag_a", "classic"), ("tag_b", "chrome")])

    def test_image_without_a_style_is_rejected(self):
        self.graffiti_mod("tag_a")
        self.styles({})
        errs = self.run_check()
        self.assertTrue(any("tag_a: graffiti image tuffd.png has no style" in e for e in errs), errs)

    def test_missing_styles_file_rejects_every_image(self):
        self.graffiti_mod("tag_a")
        self.assertTrue(any("has no style" in e for e in self.run_check()))

    def test_style_listed_for_a_mod_without_an_image_is_rejected(self):
        self.graffiti_mod("tag_a")
        self.styles({"tag_a": "classic", "gone_mod": "chrome"})
        errs = self.run_check()
        self.assertTrue(any("lists gone_mod, which has no graffiti image" in e for e in errs), errs)

    def test_repo_styles_file_covers_the_repo_mods(self):
        mapping = json.loads((ROOT / "tools/graffiti_styles.json").read_text())
        images = {p.relative_to(ROOT).parts[0] for p in ROOT.glob(f"*/{check_mods.GRAFFITI_DIR}/*.png")}
        self.assertEqual(set(mapping), images)

    def test_repo_graffiti_mods_say_to_turn_on_only_one(self):
        # They all replace the same image, so only one of them can show.
        mapping = json.loads((ROOT / "tools/graffiti_styles.json").read_text())
        self.assertGreater(len(mapping), 1)
        for folder in sorted(mapping):
            with self.subTest(mod=folder):
                manifest = json.loads((ROOT / folder / "mod.json").read_text(encoding="utf-8"))
                self.assertIn("turn on only one", manifest["description"])


def git(root, *args):
    return subprocess.run(["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                           "-c", "commit.gpgsign=false", *args],
                          cwd=root, check=True, capture_output=True, text=True)


class GitRepoCase(CheckModsCase):
    """A throwaway git repo at self.tmp, with check_mods.ROOT pointed at it."""

    def setUp(self):
        super().setUp()
        git(self.tmp, "init", "-q")
        patcher = unittest.mock.patch.object(check_mods, "ROOT", self.tmp)
        patcher.start()
        self.addCleanup(patcher.stop)

    def released(self, folder="cool_mod", version="1.0.0"):
        d = self.mod(folder, dict(GOOD, id=folder, version=version))
        (d / "CHANGELOG.md").write_bytes(f"# log\n\n## {version}\n\n- first\n".encode())
        self.commit(f"release {folder} {version}")
        return d

    def commit(self, msg):
        git(self.tmp, "add", "-A")
        git(self.tmp, "commit", "-q", "-m", msg)

    def set_version(self, d, version):
        m = json.loads((d / "mod.json").read_text())
        m["version"] = version
        (d / "mod.json").write_bytes(json.dumps(m).encode())

    def bump_errors(self, d):
        check_mods.errors.clear()
        self.quiet(check_mods.check_version_bumped, d)
        return list(check_mods.errors)


class ChangelogTest(CheckModsCase):
    def log_errors(self, text, version="1.2.0"):
        d = self.mod(manifest=dict(GOOD, version=version))
        if text is not None:
            (d / "CHANGELOG.md").write_bytes(text.encode())
        check_mods.errors.clear()
        self.quiet(check_mods.check_changelog, d)
        return list(check_mods.errors)

    def test_missing_changelog_is_rejected(self):
        self.assertTrue(any("no CHANGELOG.md" in e for e in self.log_errors(None)))

    def test_changelog_without_the_current_version_is_rejected(self):
        errs = self.log_errors("# log\n\n## 1.1.0\n- old\n")
        self.assertTrue(any("no '## 1.2.0' entry" in e for e in errs), errs)

    def test_matching_headings_pass(self):
        for text in ("## 1.2.0\n", "# log\n\n## 1.2.0\n- x\n\n## 1.1.0\n", "## v1.2.0 (2026-12-13)\n", "##  1.2.0"):
            with self.subTest(text=text):
                self.assertEqual(self.log_errors(text), [])

    def test_near_misses_are_rejected(self):
        for text in ("## 1.2.00\n", "### 1.2.0\n", "- 1.2.0\n", "## 11.2.0\n", "text ## 1.2.0\n"):
            with self.subTest(text=text):
                self.assertNotEqual(self.log_errors(text), [])

    def test_missing_version_means_1_0(self):
        d = self.mod(manifest={k: v for k, v in GOOD.items() if k != "version"})
        (d / "CHANGELOG.md").write_bytes(b"## 1.0\n")
        self.quiet(check_mods.check_changelog, d)
        self.assertEqual(check_mods.errors, [])


class VersionBumpTest(GitRepoCase):
    def test_unchanged_release_passes(self):
        self.assertEqual(self.bump_errors(self.released()), [])

    def test_committed_change_without_bump_is_rejected(self):
        d = self.released()
        (d / "main.gd").write_bytes(b"changed")
        self.commit("tweak")
        errs = self.bump_errors(d)
        self.assertTrue(any("changed since version 1.0.0" in e and "cool_mod/main.gd" in e for e in errs), errs)

    def test_uncommitted_change_without_bump_is_rejected(self):
        d = self.released()
        (d / "main.gd").write_bytes(b"changed")
        self.assertTrue(any("cool_mod/main.gd" in e for e in self.bump_errors(d)))

    def test_new_untracked_file_without_bump_is_rejected(self):
        d = self.released()
        (d / "extra.gd").write_bytes(b"new")
        self.assertTrue(any("cool_mod/extra.gd" in e for e in self.bump_errors(d)))

    def test_manifest_change_without_bump_is_rejected(self):
        d = self.released()
        m = json.loads((d / "mod.json").read_text())
        m["description"] = "new text"
        (d / "mod.json").write_bytes(json.dumps(m).encode())
        self.commit("describe")
        self.assertTrue(any("cool_mod/mod.json" in e for e in self.bump_errors(d)))

    def test_changelog_only_change_passes(self):
        d = self.released()
        (d / "CHANGELOG.md").write_bytes(b"## 1.0.0\n- reworded\n")
        self.commit("reword")
        self.assertEqual(self.bump_errors(d), [])

    def test_bump_in_the_working_tree_passes(self):
        d = self.released()
        (d / "main.gd").write_bytes(b"changed")
        self.set_version(d, "1.1.0")
        self.assertEqual(self.bump_errors(d), [])

    def test_bump_committed_with_the_change_passes(self):
        d = self.released()
        (d / "main.gd").write_bytes(b"changed")
        self.set_version(d, "1.1.0")
        self.commit("1.1.0")
        self.assertEqual(self.bump_errors(d), [])

    def test_change_after_a_committed_bump_is_rejected(self):
        d = self.released()
        self.set_version(d, "1.1.0")
        self.commit("1.1.0")
        (d / "main.gd").write_bytes(b"changed later")
        self.commit("later")
        self.assertTrue(any("changed since version 1.1.0" in e for e in self.bump_errors(d)))

    def test_other_mods_changes_do_not_count(self):
        d = self.released()
        other = self.released("other_mod")
        (other / "main.gd").write_bytes(b"changed")
        self.commit("other")
        self.assertEqual(self.bump_errors(d), [])

    def test_never_committed_mod_passes(self):
        d = self.mod("fresh_mod", dict(GOOD, id="fresh_mod"))
        self.assertEqual(self.bump_errors(d), [])


class NotGitTest(CheckModsCase):
    def test_outside_git_the_version_check_is_skipped(self):
        d = self.mod()
        with unittest.mock.patch.object(check_mods, "git",
                                        lambda *a: subprocess.CompletedProcess(a, 128, "", "not a git repository")):
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                check_mods.check_version_bumped(d)
        self.assertEqual(check_mods.errors, [])
        self.assertIn("SKIP", out.getvalue())


class MainTest(GitRepoCase):
    def run_main(self):
        with unittest.mock.patch.object(check_mods, "check_graffiti", lambda: None), \
                unittest.mock.patch.object(check_mods, "check_gdscript", lambda scripts: None):
            return self.quiet(check_mods.main)

    def test_main_returns_0_when_everything_passes(self):
        self.released()
        self.assertEqual(self.run_main(), 0)

    def test_main_returns_1_when_a_check_fails(self):
        self.released()
        self.mod("bad_mod", dict(GOOD, id="bad_mod", tags=["Nope"]))
        self.assertEqual(self.run_main(), 1)

    def test_main_returns_1_without_a_changelog(self):
        self.released()
        (self.tmp / "cool_mod/CHANGELOG.md").unlink()
        self.assertEqual(self.run_main(), 1)

    def test_main_returns_1_for_a_change_without_a_bump(self):
        d = self.released()
        (d / "main.gd").write_bytes(b"changed")
        self.assertEqual(self.run_main(), 1)

    def test_main_returns_1_when_there_are_no_mods(self):
        self.assertEqual(self.run_main(), 1)


if __name__ == "__main__":
    unittest.main()
