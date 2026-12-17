"""Checks every mod against the loader rules listed in the README.

Usage: python tools/check_mods.py
Exits 1 if any check fails. Needs only the standard library; with Pillow and
the Impact font it also checks the graffiti image, and with `godot` on PATH it
parse-checks the GDScript. Checks it cannot run are reported as SKIP.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TAGS = {"UI", "Items", "Weapons", "Vehicles", "Characters", "Clothing", "World",
        "Audio", "Visuals", "Quality of Life", "Translations"}
MAX_LEN = {"name": 64, "version": 32, "author": 64, "description": 2000}
GAMEPLAY_REPLACE = {".gd", ".tscn", ".tres", ".res"}
GRAFFITI_DIR = "replace/assets/Community/Graffiti"
MAKE_TAG = Path(__file__).resolve().parent / "make_tag.py"

errors = []


def fail(msg):
    errors.append(msg)
    print("FAIL", msg)


def skip(msg):
    print("SKIP", msg)


def check_manifest(mod_dir):
    name = mod_dir.name
    path = mod_dir / "mod.json"
    if path.stat().st_size > 64 * 1024:
        fail(f"{name}: mod.json is over 64 KB")
    try:
        m = json.loads(path.read_text(encoding="utf-8"))
    except ValueError as e:
        fail(f"{name}: mod.json does not parse: {e}")
        return
    if not isinstance(m, dict):
        fail(f"{name}: mod.json is not a JSON object")
        return
    mod_id = m.get("id")
    if not isinstance(mod_id, str) or not re.fullmatch(r"[a-z0-9_]{2,40}", mod_id):
        fail(f"{name}: id {mod_id!r} is not 2-40 characters of a-z, 0-9, _")
    elif mod_id != name:
        fail(f"{name}: id {mod_id!r} differs from the folder name")
    for key, limit in MAX_LEN.items():
        value = m.get(key)
        if value is not None and (not isinstance(value, str) or len(value) > limit):
            fail(f"{name}: {key} must be text of at most {limit} characters")
    kind = m.get("kind", "client")
    if kind not in ("client", "gameplay"):
        fail(f"{name}: kind {kind!r} is not client or gameplay")
    if type(m.get("mod_api")) is not int or m.get("mod_api") != 1:
        fail(f"{name}: mod_api must be the integer 1")
    tags = m.get("tags", [])
    if not isinstance(tags, list) or not all(isinstance(t, str) for t in tags):
        fail(f"{name}: tags must be a list of text")
    else:
        for tag in tags:
            if tag not in TAGS:
                fail(f"{name}: tag {tag!r} is not an allowed Workshop tag")
    if "workshop_id" in m and (type(m["workshop_id"]) is not int or m["workshop_id"] <= 0):
        fail(f"{name}: workshop_id must be a whole number above 0")
    entry = m.get("entry")
    if entry is not None:
        if not isinstance(entry, str):
            fail(f"{name}: entry must be text")
        else:
            target = (mod_dir / entry).resolve()
            if not target.is_relative_to(mod_dir.resolve()):
                fail(f"{name}: entry {entry!r} is outside the mod folder")
            elif not target.is_file():
                fail(f"{name}: entry {entry!r} does not exist in the mod folder")
    if kind == "client":
        replaced = [p for p in (mod_dir / "replace").rglob("*")
                    if p.suffix.lower() in GAMEPLAY_REPLACE]
        if replaced:
            fail(f"{name}: client mod replaces {replaced[0].name}, which makes it gameplay")
    print("ok  ", f"{name}/mod.json")


def check_graffiti():
    """Every graffiti image a mod replaces must have a make_tag.py style in
    tools/graffiti_styles.json and match that style's output exactly."""
    try:
        import PIL  # noqa: F401
    except ImportError:
        skip("graffiti image checks (Pillow is not installed)")
        return
    styles_file = ROOT / "tools/graffiti_styles.json"
    styles = json.loads(styles_file.read_text(encoding="utf-8")) if styles_file.is_file() else {}
    images = sorted(ROOT.glob(f"*/{GRAFFITI_DIR}/*.png"))
    for path in images:
        mod = path.relative_to(ROOT).parts[0]
        if mod not in styles:
            fail(f"{mod}: graffiti image {path.name} has no style in tools/graffiti_styles.json")
        else:
            check_tag_image(path, styles[mod])
    for mod in sorted(set(styles) - {p.relative_to(ROOT).parts[0] for p in images}):
        fail(f"tools/graffiti_styles.json lists {mod}, which has no graffiti image")


def check_tag_image(path, style):
    from PIL import Image
    label = path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else path.name
    img = Image.open(path)
    if img.size != (1024, 1024) or img.mode != "RGBA":
        fail(f"{label} is {img.size} {img.mode}, must be (1024, 1024) RGBA")
        return
    print("ok  ", f"{label} is 1024x1024 RGBA")
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "tag.png"
        run = subprocess.run([sys.executable, str(MAKE_TAG), str(out), "--style", style],
                             capture_output=True, text=True)
        if run.returncode != 0:
            skip(f"{label}: make_tag.py rebuild (it failed: {run.stderr.strip().splitlines()[-1:]})")
            return
        # Compare every RGBA byte: ImageChops.difference().getbbox() on RGBA
        # only looks at alpha, so it would miss a recoloured image.
        if Image.open(out).convert("RGBA").tobytes() != img.convert("RGBA").tobytes():
            fail(f"{label} differs from make_tag.py --style {style}")
        else:
            print("ok  ", f"{label} matches make_tag.py --style {style} pixel for pixel")


def check_gdscript(scripts):
    godot = shutil.which("godot")
    if not godot:
        skip("GDScript parse check (godot is not on PATH)")
        return
    for script in scripts:
        with tempfile.TemporaryDirectory() as tmp:
            Path(tmp, "project.godot").write_text('config_version=5\n[application]\nconfig/name="check"\n')
            shutil.copy(script, Path(tmp, script.name))
            run = subprocess.run([godot, "--headless", "--path", tmp, "--check-only",
                                  "--script", script.name],
                                 capture_output=True, text=True, timeout=120)
            output = run.stdout + run.stderr
            rel = script.relative_to(ROOT).as_posix()
            if run.returncode != 0 or "SCRIPT ERROR" in output or "Parse Error" in output:
                fail(f"{rel} does not parse:\n{output.strip()}")
            else:
                print("ok  ", f"{rel} parses")


def manifest_version(text):
    try:
        m = json.loads(text)
    except ValueError:
        return None
    return str(m.get("version", "1.0")) if isinstance(m, dict) else None


def check_changelog(mod_dir):
    """The mod's CHANGELOG.md must have a '## <version>' entry for its version."""
    name = mod_dir.name
    version = manifest_version((mod_dir / "mod.json").read_text(encoding="utf-8"))
    if version is None:
        return  # check_manifest already reports a broken manifest
    log = mod_dir / "CHANGELOG.md"
    if not log.is_file():
        fail(f"{name}: no CHANGELOG.md (add a '## {version}' entry)")
    elif not re.search(rf"^##\s+v?{re.escape(version)}(\s|$)", log.read_text(encoding="utf-8"), re.M):
        fail(f"{name}: CHANGELOG.md has no '## {version}' entry")
    else:
        print("ok  ", f"{name}/CHANGELOG.md has {version}")


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)


def check_version_bumped(mod_dir):
    """Files in a mod must not change after the commit that set its version:
    a change needs a new version (and changelog entry)."""
    name = mod_dir.name
    rel = f"{name}/mod.json"
    if git("rev-parse", "--git-dir").returncode != 0:
        skip(f"{name}: version check (not a git repository)")
        return
    version = manifest_version((mod_dir / "mod.json").read_text(encoding="utf-8"))
    history = git("log", "--format=%H", "--", rel).stdout.split()
    if version is None or not history:
        return  # broken manifest (reported elsewhere) or a mod never committed
    # Walk back from the newest commit while the committed version is the
    # current one; the last such commit is where this version was set.
    set_at = None
    for commit in history:
        if manifest_version(git("show", f"{commit}:{rel}").stdout) != version:
            break
        set_at = commit
    if set_at is None:
        print("ok  ", f"{name}: version {version} is new (not committed yet)")
        return
    changed = [f for f in git("diff", "--name-only", set_at, "--", name).stdout.split()
               if f != f"{name}/CHANGELOG.md"]
    changed += [f for f in git("ls-files", "--others", "--exclude-standard", "--", name).stdout.split()
                if f != f"{name}/CHANGELOG.md"]
    if changed:
        fail(f"{name}: changed since version {version} was set ({', '.join(sorted(set(changed)))}); "
             f"bump the version in mod.json and add a CHANGELOG.md entry")
    else:
        print("ok  ", f"{name}: no changes since version {version}")


def main():
    mods = sorted(p.parent for p in ROOT.glob("*/mod.json"))
    if not mods:
        fail("no mod folders found")
    for mod_dir in mods:
        check_manifest(mod_dir)
        check_changelog(mod_dir)
        check_version_bumped(mod_dir)
    check_graffiti()
    check_gdscript(sorted(p for d in mods for p in d.rglob("*.gd")))
    print(f"\n{len(errors)} problem(s)" if errors else "\nall checks passed")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
