"""The README's graffiti preview must match the committed tag images."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PREVIEW = ROOT / "docs/images/graffiti-preview.png"
sys.path.insert(0, str(ROOT / "tools"))

try:
    from PIL import Image
    import make_preview  # needs Pillow too
except ImportError:
    Image = None


def pixels(path):
    with Image.open(path) as img:
        return img.size, img.convert("RGB").tobytes()


@unittest.skipUnless(Image, "Pillow is not installed")
class PreviewTest(unittest.TestCase):
    def test_committed_preview_is_up_to_date(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp, "preview.png")
            run = subprocess.run([sys.executable, str(ROOT / "tools/make_preview.py"), str(out)],
                                 capture_output=True, text=True)
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertEqual(pixels(out), pixels(PREVIEW),
                             "docs/images/graffiti-preview.png is stale: run python tools/make_preview.py")

    def test_preview_shows_every_graffiti_mod(self):
        mods = set(json.loads((ROOT / "tools/graffiti_styles.json").read_text(encoding="utf-8")))
        self.assertEqual({p.relative_to(ROOT).parts[0] for p in make_preview.TAGS}, mods)

    def test_readme_shows_the_preview(self):
        self.assertIn("docs/images/graffiti-preview.png", (ROOT / "README.md").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
