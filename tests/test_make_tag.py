"""Tests for tools/make_tag.py: CLI errors and the graffiti styles."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAKE_TAG = ROOT / "tools/make_tag.py"
FONT = Path("C:/Windows/Fonts/impact.ttf")
CLASSIC = ROOT / "drip_graffiti/replace/assets/Community/Graffiti/tuffd.png"
CHROME = ROOT / "chrome_graffiti/replace/assets/Community/Graffiti/tuffd.png"
NEON = ROOT / "neon_graffiti/replace/assets/Community/Graffiti/tuffd.png"

try:
    from PIL import Image
except ImportError:
    Image = None


def make_tag(*args):
    return subprocess.run([sys.executable, str(MAKE_TAG), *map(str, args)], capture_output=True, text=True)


def rgba(path):
    with Image.open(path) as img:
        return img.convert("RGBA")


@unittest.skipUnless(Image, "Pillow is not installed")
class CliTest(unittest.TestCase):
    def test_no_arguments_prints_usage_and_exits_2(self):
        run = make_tag()
        self.assertEqual(run.returncode, 2)
        self.assertIn("usage:", run.stderr)

    def test_unknown_style_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            run = make_tag(Path(tmp, "x.png"), "--style", "plaid")
            self.assertEqual(run.returncode, 2)
            self.assertIn("invalid choice: 'plaid'", run.stderr)
            self.assertFalse(Path(tmp, "x.png").exists())

    def test_missing_font_is_a_clear_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            run = make_tag(Path(tmp, "x.png"), "--font", Path(tmp, "nope.ttf"))
            self.assertEqual(run.returncode, 1)
            self.assertIn("font not found", run.stderr)


@unittest.skipUnless(Image and FONT.is_file(), "needs Pillow and the Impact font")
class StylesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        tmp = Path(cls.tmp.name)
        cls.default = tmp / "default.png"
        cls.chrome = tmp / "chrome.png"
        cls.neon = tmp / "neon.png"
        for out, extra in ((cls.default, []), (cls.chrome, ["--style", "chrome"]), (cls.neon, ["--style", "neon"])):
            run = make_tag(out, *extra)
            assert run.returncode == 0, run.stderr

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_default_style_is_the_committed_classic_tag(self):
        self.assertEqual(rgba(self.default).tobytes(), rgba(CLASSIC).tobytes())

    def test_chrome_style_is_the_committed_chrome_tag(self):
        self.assertEqual(rgba(self.chrome).tobytes(), rgba(CHROME).tobytes())

    def test_neon_style_is_the_committed_neon_tag(self):
        self.assertEqual(rgba(self.neon).tobytes(), rgba(NEON).tobytes())

    def test_styles_share_the_shape(self):
        shape = rgba(self.default).getchannel("A").tobytes()
        for path in (self.chrome, self.neon):
            with self.subTest(style=path.stem):
                self.assertEqual(rgba(path).getchannel("A").tobytes(), shape)

    def test_styles_differ_in_colour(self):
        styles = {p.stem: rgba(p).convert("RGB").tobytes() for p in (self.default, self.chrome, self.neon)}
        for a, b in (("default", "chrome"), ("default", "neon"), ("chrome", "neon")):
            with self.subTest(pair=(a, b)):
                self.assertNotEqual(styles[a], styles[b])

    def test_output_is_1024_square_rgba(self):
        for path in (self.default, self.chrome, self.neon):
            with self.subTest(path=path.name):
                with Image.open(path) as img:
                    self.assertEqual((img.size, img.mode), ((1024, 1024), "RGBA"))


if __name__ == "__main__":
    unittest.main()
