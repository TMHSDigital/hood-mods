"""Builds the release zips: dist/<id>-<version>.zip for each mod folder.

Usage: python tools/package.py
Each zip holds <id>/... with only the mod's files tracked by git, taken as
committed (so line endings do not depend on the checkout), and installs by
dropping it into the mods folder. Standard library only.
"""
import json
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "dist"
# The game never allows these in a mod (README, "Safety").
FORBIDDEN_NAMES = {"override.cfg", "project.godot"}
FORBIDDEN_SUFFIXES = {".dll", ".so", ".dylib", ".exe", ".gdextension"}


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True,
                          capture_output=True, text=True).stdout


def committed_bytes(path):
    # The committed blob, not the working-tree file: a checkout with
    # core.autocrlf=true has CRLF on disk, which would change the zip.
    return subprocess.run(["git", "cat-file", "blob", f"HEAD:{path}"], cwd=ROOT,
                          check=True, capture_output=True).stdout


def mod_dirs():
    return sorted(p.parent for p in ROOT.glob("*/mod.json"))


def package(mod_dir):
    name = mod_dir.name
    files = git("ls-files", "-z", "--", name).split("\0")
    files = [f for f in files if f]
    if f"{name}/mod.json" not in files:
        return f"{name}: mod.json is not tracked by git"
    if git("status", "--porcelain", "--", name).strip():
        return f"{name}: uncommitted changes; commit them before packaging"
    bad = [f for f in files
           if Path(f).name.lower() in FORBIDDEN_NAMES
           or Path(f).suffix.lower() in FORBIDDEN_SUFFIXES]
    if bad:
        return f"{name}: files a mod may not ship: {', '.join(bad)}"
    manifest = json.loads(committed_bytes(f"{name}/mod.json").decode("utf-8"))
    if manifest.get("id") != name:
        return f"{name}: mod.json id {manifest.get('id')!r} differs from the folder name"
    version = str(manifest.get("version", "1.0"))
    DIST.mkdir(exist_ok=True)
    out = DIST / f"{name}-{version}.zip"
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(files):
            # Fixed timestamp and committed bytes, so the same commit always
            # gives the same zip on any machine.
            info = zipfile.ZipInfo(f, date_time=(1980, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, committed_bytes(f))
    print(f"{out.relative_to(ROOT).as_posix()}  ({len(files)} files)")
    return None


def main():
    errors = [e for e in (package(d) for d in mod_dirs()) if e]
    for e in errors:
        print("error:", e, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
