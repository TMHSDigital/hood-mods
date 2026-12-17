"""Installs the mods committed in this repo into HOOD's mods folder, and keeps them current.

Usage: python tools/sync_game_mods.py [--dry-run] [--mods-dir DIR]

Every folder in the current commit that holds a mod.json is installed as a
copy of its committed files (the same files tools/package.py zips), in a
folder named after the mod's id. Run it by hand, or let the git hooks in
.githooks/ run it after each commit, merge and checkout (docs/DEVELOPMENT.md).

It copies rather than links: HOOD's loader never follows links or junctions.
It skips a mod folder that is one, and refuses a mod that holds one.

It changes only folders it installed. It records each one, with a hash of
every file, in .git/hood-mods-sync.json. A recorded folder is updated when the
mod changes and deleted when the mod leaves the repo, unless something in it
was changed by hand since: then it is left alone, with a warning. A folder it
did not install is left alone too, unless it already matches the commit
exactly, in which case it is taken over. Links and junctions are never
followed, changed or removed.

HOOD itself writes into an installed mod.json when you publish the mod to the
Steam Workshop: it adds the item's workshop_id, can change the tags, and
rewrites the layout. Those changes are not counted as hand edits. An update
keeps the installed workshop_id, so it is never overwritten or lost, and
keeps tags the game set unless the repo changed them too. A mod that leaves
the repo is not deleted while its mod.json holds a workshop_id.

The mods folder is %APPDATA%\\Godot\\app_userdata\\HOOD\\mods unless
HOOD_MODS_DIR or --mods-dir names another. Standard library only.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
from package import FORBIDDEN_NAMES, FORBIDDEN_SUFFIXES  # noqa: E402

STATE_FILE = "hood-mods-sync.json"
ID_RE = re.compile(r"[a-z0-9_]{2,40}")
# The git hooks sync only from the checkout named here, and only on SYNC_BRANCH.
CHECKOUT_KEY = "hoodmods.syncCheckout"
SYNC_BRANCH = "main"
# Staging folders start with "." so the game never loads them (its loader
# skips folders whose names start with a dot).
STAGE = ".{}.sync-tmp"
OLD = ".{}.sync-old"
MANIFEST = "mod.json"
# The mod.json fields HOOD writes when it publishes a mod to the Steam Workshop.
GAME_FIELDS = ("workshop_id", "tags")


class SyncError(Exception):
    pass


def git(root, *args, data=None, check=True):
    r = subprocess.run(["git", *args], cwd=root, input=data, capture_output=True)
    if check and r.returncode:
        err = r.stderr.decode("utf-8", "replace").strip()
        raise SyncError(f"git {' '.join(args)} failed: {err}")
    return r.stdout


def git_text(root, *args, check=True):
    return git(root, *args, check=check).decode("utf-8").strip()


def same_path(a, b):
    return os.path.normcase(os.path.realpath(a)) == os.path.normcase(os.path.realpath(b))


def is_link(path):
    """True for a symlink or a Windows junction (or any other reparse point)."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return False
    return stat.S_ISLNK(st.st_mode) or bool(
        getattr(st, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)


def object_hash(data, algo):
    """The id git gives a blob holding these bytes."""
    return hashlib.new(algo, b"blob %d\0" % len(data) + data).hexdigest()


def read_blobs(root, shas, missing_ok=False):
    """{sha: bytes} for the given blob ids, in one git call. With missing_ok, a
    blob git no longer has maps to None."""
    shas = list(dict.fromkeys(shas))
    if not shas:
        return {}
    out = git(root, "cat-file", "--batch", data="".join(s + "\n" for s in shas).encode())
    blobs, pos = {}, 0
    for sha in shas:
        nl = out.index(b"\n", pos)
        header = out[pos:nl].split()
        if missing_ok and len(header) == 2 and header[1] == b"missing":
            blobs[sha], pos = None, nl + 1
            continue
        if len(header) != 3:
            raise SyncError(f"git cannot read object {sha}")
        size = int(header[2])
        blobs[sha] = out[nl + 1:nl + 1 + size]
        pos = nl + 1 + size + 1
    return blobs


def committed_mods(root):
    """The mods in HEAD as {id: {"folder": name, "files": {rel: blob}}}, and problems."""
    listing = git(root, "ls-tree", "-r", "-z", "--full-tree", "HEAD").decode("utf-8")
    tree = {}
    for entry in filter(None, listing.split("\0")):
        meta, path = entry.split("\t", 1)
        mode, _kind, sha = meta.split()
        tree[path] = (mode, sha)
    folders = sorted(p.split("/")[0] for p in tree
                     if p.count("/") == 1 and p.endswith("/mod.json"))
    manifests = read_blobs(root, [tree[f"{f}/mod.json"][1] for f in folders])
    mods, problems = {}, []
    for folder in folders:
        files, bad = {}, []
        for path, (mode, sha) in tree.items():
            if not path.startswith(folder + "/"):
                continue
            rel = path[len(folder) + 1:]
            name = rel.rsplit("/", 1)[-1]
            if mode not in ("100644", "100755"):
                bad.append(f"{rel} is a link or submodule")
            elif name.lower() in FORBIDDEN_NAMES or Path(name).suffix.lower() in FORBIDDEN_SUFFIXES:
                bad.append(f"{rel} is a file the game never allows")
            files[rel] = sha
        try:
            manifest = json.loads(manifests[tree[f"{folder}/mod.json"][1]].decode("utf-8"))
            mod_id = manifest.get("id") if isinstance(manifest, dict) else None
        except ValueError:
            mod_id = None
            bad.append("mod.json does not parse")
        if not bad and not (isinstance(mod_id, str) and ID_RE.fullmatch(mod_id)):
            bad.append(f"id {mod_id!r} is not 2-40 characters of a-z, 0-9, _")
        elif not bad and mod_id != folder:
            bad.append(f"id {mod_id!r} differs from the folder name")
        elif not bad and mod_id in mods:
            bad.append(f"id {mod_id!r} is used by another mod too")
        if bad:
            problems.append(f"{folder}: not installed: " + "; ".join(bad))
        else:
            mods[mod_id] = {"folder": folder, "files": files}
    return mods, problems


def scan(folder, algo):
    """{rel: blob id} for every file in folder, or None if it holds a link or
    anything that is not a plain file or folder."""
    files = {}

    def walk(d, prefix):
        with os.scandir(d) as entries:
            for e in entries:
                path = os.path.join(d, e.name)
                if is_link(path):
                    return False
                if e.is_dir(follow_symlinks=False):
                    if not walk(path, prefix + e.name + "/"):
                        return False
                elif e.is_file(follow_symlinks=False):
                    files[prefix + e.name] = object_hash(Path(path).read_bytes(), algo)
                else:
                    return False
        return True

    return files if walk(folder, "") else None


def normalize(value):
    """JSON data with whole-number floats as ints: HOOD writes 1 as 1.0."""
    if isinstance(value, float) and value.is_integer():
        return int(value)
    if isinstance(value, list):
        return [normalize(v) for v in value]
    if isinstance(value, dict):
        return {k: normalize(v) for k, v in value.items()}
    return value


def parse_manifest(data):
    """The manifest in these bytes as a dict, or None."""
    if data is None:
        return None
    try:
        m = json.loads(data.decode("utf-8-sig"))
    except ValueError:
        return None
    return normalize(m) if isinstance(m, dict) else None


def core(manifest):
    """A manifest without the fields the game writes when publishing."""
    return {k: v for k, v in manifest.items() if k not in GAME_FIELDS}


def merge_manifest(installed, base, repo):
    """The manifest to install: the repo's, with the installed workshop_id
    (never overwritten), and with tags the game changed kept unless the repo
    changed them as well. base is the manifest that was installed, or None."""
    merged = dict(repo)
    if "workshop_id" in installed:
        merged["workshop_id"] = installed["workshop_id"]
    if (base is not None and "tags" in installed and installed.get("tags") != base.get("tags")
            and repo.get("tags") == base.get("tags")):
        merged["tags"] = installed["tags"]
    return merged


def same_files(target, current, files, manifests, base=None):
    """True if the scanned folder holds these files. A mod.json counts as the
    same when it differs only in layout and in what the game writes when
    publishing (merge_manifest would leave it as it is). base is the manifest
    the sync last installed there, or None."""
    if current == files:
        return True
    if current is None or current.keys() != files.keys() or MANIFEST not in files:
        return False
    if any(current[rel] != sha for rel, sha in files.items() if rel != MANIFEST):
        return False
    try:
        installed = parse_manifest((target / MANIFEST).read_bytes())
    except OSError:
        return False
    want = parse_manifest(manifests.get(files[MANIFEST]))
    if installed is None or want is None or core(installed) != core(want):
        return False
    return merge_manifest(installed, base, want) == installed


def remove_tree(path):
    """Deletes a folder this script made. Refuses links and junctions."""
    if is_link(path):
        raise SyncError(f"{path} is a link or junction; not removing it")
    shutil.rmtree(path)


def rename(src, dst, tries=8):
    """Renames a folder, retrying a moment while Windows refuses because
    something (often a virus scanner) still has a fresh file open."""
    for attempt in range(tries):
        try:
            src.rename(dst)
            return
        except PermissionError:
            if attempt == tries - 1:
                raise
            time.sleep(0.05 * (attempt + 1))


def install(mods_dir, mod_id, files, blobs, overrides=None):
    """Writes the mod into a hidden staging folder, then swaps it in. overrides
    maps a file to the bytes to write in place of its blob."""
    target = mods_dir / mod_id
    stage, old = mods_dir / STAGE.format(mod_id), mods_dir / OLD.format(mod_id)
    for leftover in (stage, old):
        if leftover.exists() or is_link(leftover):
            remove_tree(leftover)
    for rel, sha in files.items():
        path = stage / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes((overrides or {}).get(rel, blobs.get(sha)))
    if target.exists():
        rename(target, old)
        try:
            rename(stage, target)
        except OSError:
            rename(old, target)
            raise
        remove_tree(old)
    else:
        rename(stage, target)


def state_path(root):
    common = Path(git_text(root, "rev-parse", "--git-common-dir"))
    return (common if common.is_absolute() else root / common) / STATE_FILE


def load_state(path, log):
    try:
        state = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(state, dict) and isinstance(state.get("mods_dirs"), dict):
            return state
        log(f"warning: {path} is not a sync record; starting a new one")
    except FileNotFoundError:
        pass
    except ValueError:
        log(f"warning: {path} does not parse; starting a new one")
    return {"version": 1, "mods_dirs": {}}


def save_state(path, state):
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(state, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def sync(root, mods_dir, dry_run=False, log=print):
    """Brings mods_dir in step with HEAD. Returns the number of problems."""
    algo = git_text(root, "rev-parse", "--show-object-format", check=False)
    if algo not in ("sha1", "sha256"):
        algo = "sha1"  # git older than 2.25 has only SHA-1 repositories
    mods, problems = committed_mods(root)
    for p in problems:
        log(f"error: {p}")
    spath = state_path(root)
    state = load_state(spath, log)
    key = os.path.normcase(os.path.abspath(mods_dir))
    owned = state["mods_dirs"].get(key, {})
    new_owned = {}
    plan = []  # (verb, id, files, overrides)
    up_to_date = 0
    manifests = read_blobs(root, [f[MANIFEST] for f in
                                  [m["files"] for m in mods.values()] + list(owned.values())
                                  if MANIFEST in f], missing_ok=True)

    def installed_manifest(target):
        try:
            return parse_manifest((target / MANIFEST).read_bytes())
        except OSError:
            return None

    def recorded_manifest(recorded):
        return parse_manifest(manifests.get(recorded.get(MANIFEST)))

    def workshop_note(mod_id, installed, repo):
        have, want = installed.get("workshop_id"), repo.get("workshop_id")
        if have is not None and have != want:
            log(f"note: {mod_id}: the installed mod.json has workshop_id {have}, kept; "
                + (f"the repo has {want}" if want is not None else "add it to the repo's mod.json"))

    for mod_id, mod in sorted(mods.items()):
        files = mod["files"]
        target = mods_dir / mod_id
        if is_link(target):
            log(f"skip {mod_id}: {target} is a link or junction; left alone")
            problems.append(mod_id)
            continue
        if not target.exists():
            plan.append(("install", mod_id, files, None))
            continue
        if not target.is_dir():
            log(f"skip {mod_id}: {target} is a file, not a folder; left alone")
            problems.append(mod_id)
            continue
        current = scan(target, algo)
        base = recorded_manifest(owned[mod_id]) if mod_id in owned else None
        installed = installed_manifest(target) if current is not None else None
        repo = parse_manifest(manifests.get(files.get(MANIFEST)))
        if same_files(target, current, files, manifests, base):
            up_to_date += 1
            if mod_id not in owned:
                log(f"adopt {mod_id}: already matches the commit")
            new_owned[mod_id] = files
            if installed is not None and repo is not None:
                workshop_note(mod_id, installed, repo)
        elif mod_id in owned and same_files(target, current, owned[mod_id], manifests, base):
            overrides = None
            if installed is not None and repo is not None:
                merged = merge_manifest(installed, base, repo)
                workshop_note(mod_id, installed, repo)
                if merged != repo:
                    overrides = {MANIFEST: (json.dumps(merged, indent="\t", ensure_ascii=False)
                                            + "\n").encode("utf-8")}
            plan.append(("update", mod_id, files, overrides))
        else:
            why = ("was changed by hand since it was installed" if mod_id in owned
                   else "was not installed by this script and differs from the commit")
            log(f"skip {mod_id}: {target} {why}; left alone "
                "(delete the folder to let the sync reinstall it)")
            problems.append(mod_id)
            if mod_id in owned:
                new_owned[mod_id] = owned[mod_id]

    for mod_id, recorded in sorted(owned.items()):
        if mod_id in mods:
            continue
        target = mods_dir / mod_id
        if not target.exists() and not is_link(target):
            log(f"forget {mod_id}: its folder is already gone")
        elif (is_link(target) or not target.is_dir()
              or not same_files(target, scan(target, algo), recorded, manifests,
                                recorded_manifest(recorded))):
            log(f"keep {mod_id}: no longer in the repo, but {target} was changed "
                "since it was installed; left alone and no longer managed")
        elif "workshop_id" in (installed_manifest(target) or {}):
            log(f"keep {mod_id}: no longer in the repo, but its mod.json holds a Steam "
                "Workshop workshop_id; left alone and no longer managed")
        else:
            plan.append(("remove", mod_id, recorded, None))

    if plan and not dry_run:
        blobs = read_blobs(root, [s for verb, _, files, _ in plan if verb != "remove"
                                  for s in files.values()])
    for verb, mod_id, files, overrides in plan:
        target = mods_dir / mod_id
        if dry_run:
            log(f"would {verb} {mod_id} ({len(files)} files)")
            continue
        try:
            if verb == "remove":
                remove_tree(target)
            else:
                install(mods_dir, mod_id, files, blobs, overrides)
                new_owned[mod_id] = files
            log(f"{verb} {mod_id} ({len(files)} files)")
        except (OSError, SyncError) as e:
            log(f"error: could not {verb} {mod_id}: {e}")
            problems.append(mod_id)
            if verb == "remove" or mod_id in owned:
                new_owned[mod_id] = owned.get(mod_id, files)

    if not dry_run:
        if new_owned:
            state["mods_dirs"][key] = new_owned
        else:
            state["mods_dirs"].pop(key, None)
        save_state(spath, state)

    dirty = {line[3:].split("/", 1)[0] for line in
             git_text(root, "status", "--porcelain", "--", *[m["folder"] for m in mods.values()]
                      ).splitlines() if line} if mods else set()
    for folder in sorted(dirty):
        log(f"note: {folder} has uncommitted changes; the game gets the committed version")
    log(f"{'dry run: ' if dry_run else ''}{len(mods)} mods in the repo, {up_to_date} already "
        f"up to date, {len(plan)} {'to change' if dry_run else 'changed'}, "
        f"{len(problems)} problems, in {mods_dir}")
    return len(problems)


def default_mods_dir():
    if os.environ.get("HOOD_MODS_DIR"):
        return Path(os.environ["HOOD_MODS_DIR"])
    if os.environ.get("APPDATA"):
        return Path(os.environ["APPDATA"], "Godot", "app_userdata", "HOOD", "mods")
    return None


def linked_worktree(root):
    git_dir, common = git_text(root, "rev-parse", "--git-dir", "--git-common-dir").splitlines()
    return not same_path(root / git_dir, root / common)


def hook_skip_reason(root):
    """Why a hook run should do nothing here, or "" if it should sync."""
    want = git_text(root, "config", "--get", CHECKOUT_KEY, check=False)
    if not want:
        return f"{CHECKOUT_KEY} is not set for this clone"
    top = git_text(root, "rev-parse", "--show-toplevel")
    if not same_path(top, want):
        return f"{top} is not the sync checkout ({want})"
    branch = git_text(root, "symbolic-ref", "--short", "-q", "HEAD", check=False)
    if branch != SYNC_BRANCH:
        return f"on {branch or 'a detached HEAD'}, not {SYNC_BRANCH}"
    return ""


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--dry-run", action="store_true", help="show what would change; change nothing")
    parser.add_argument("--mods-dir", type=Path, help="the game's mods folder "
                        "(default: HOOD_MODS_DIR, else %%APPDATA%%\\Godot\\app_userdata\\HOOD\\mods)")
    parser.add_argument("--from-hook", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    try:
        if linked_worktree(ROOT):
            print("skipped: this is a linked worktree; sync from the main checkout")
            return 0
        if args.from_hook:
            reason = hook_skip_reason(ROOT)
            if reason:
                print(f"skipped: {reason}")
                return 0
        mods_dir = args.mods_dir or default_mods_dir()
        if mods_dir is None or not mods_dir.is_dir():
            print(f"{'skipped' if args.from_hook else 'error'}: no mods folder at {mods_dir} "
                  "(start HOOD once, or pass --mods-dir or set HOOD_MODS_DIR)")
            return 0 if args.from_hook else 1
        return 1 if sync(ROOT, mods_dir, dry_run=args.dry_run) else 0
    except SyncError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
