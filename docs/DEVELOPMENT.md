# Development

How the mods are built, checked, tested and released, plus notes on HOOD's mod format.

## Layout

| Path | What it is |
| --- | --- |
| `custom_liveries/`, `custom_graffiti/`, `street_sweeper/`, `street_arsenal/`, `back_alley/`, `doorman/`, `street_tune/`, `street_nitro/`, `street_hop/`, `street_flip/`, `street_cruise/`, `street_ramps/`, `street_gravity/`, `bullet_time/`, `street_grade/`, `street_glow/`, `street_rain/`, `street_trails/`, `street_fov/`, `title_storm/`, `grand_entrance/`, `street_scan/`, `sky_show/`, `street_rush/`, `street_storm/`, `street_aurora/`, `dash_speedo/`, `street_compass/`, `street_shots/`, `street_crosshair/`, `street_mix/`, `street_echo/`, `drip_graffiti/`, `chrome_graffiti/`, `neon_graffiti/` | One folder per mod. Each has a `mod.json`, a `CHANGELOG.md`, and its code (`main.gd`) or replacement files (`replace/...`). |
| `tools/check_mods.py` | Checks every mod against the loader's rules. This is the release gate. |
| `tools/package.py` | Builds one release zip per mod. |
| `tools/sync_game_mods.py` | Copies the committed mods into the game's mods folder and keeps them current. |
| `.githooks/` | Git hooks that run `sync_game_mods.py` after each commit, merge and checkout. |
| `tools/make_tag.py` | Draws the graffiti tag images. |
| `tools/graffiti_styles.json` | Which `make_tag.py` style each graffiti mod uses. |
| `tools/make_preview.py` | Draws the README's graffiti preview from the tag images. Rerun it after changing a tag; a test checks it's current. |
| `tests/` | Tests: `unittest`, plus headless Godot runners in `tests/godot/`. |

Requirements: Python 3.9+, [Pillow](https://pypi.org/project/Pillow/) (`pip install pillow`) for the image tools, the Impact font for the graffiti images, and [Godot 4](https://godotengine.org/) on `PATH` as `godot` (or set `GODOT`) for the GDScript checks and tests. Anything that's missing is reported as `SKIP`, not as a failure.

## Check

```
python tools/check_mods.py
```

This checks:
- each `mod.json` against the loader's rules (below);
- that each mod's `CHANGELOG.md` has an entry for its version, and that no mod changed since its version was set;
- that each graffiti image is 1024x1024 RGBA and matches `make_tag.py` exactly for that mod's style;
- that the GDScript parses.

It exits 1 on any problem.

## Test

```
python -m unittest discover -s tests
python -m unittest discover -s tests -p test_liveries.py    # one file
```

The mod scripts are tested by running them in headless Godot against a fake `hood` API (`tests/godot/*_runner.gd`). Each runner reports every case as its own subtest and takes about 30 seconds.

CI (`.github/workflows/ci.yml`) runs `check_mods.py` and the whole suite on every push and pull request, on Linux with a checksum-verified Godot. CI has no Impact font, so the graffiti rebuild checks are skipped there; run them locally before changing a tag.

## Play in the game while you work

`tools/sync_game_mods.py` installs every mod in the current commit into HOOD's mods folder, so a new or changed mod is in the game as soon as you commit it:

```
python tools/sync_game_mods.py --dry-run    # show what would change
python tools/sync_game_mods.py              # do it
```

- **What it installs.** Every folder with a `mod.json`, under the mod's id, holding the mod's committed files: the same files `package.py` zips. Uncommitted edits and untracked files are left out; it says which mods have them.
- **Copies, not links.** HOOD's loader never follows links or junctions. It skips a mod folder that is one, and refuses a mod that holds one. A copy is the only kind of install it loads.
- **What it touches.** Only folders it installed. It records them, with a hash of every file, in `.git/hood-mods-sync.json`. It updates a recorded folder when the mod changes and deletes it when the mod leaves the repo. If you changed anything in an installed folder by hand, it leaves that folder alone and says so; delete the folder to have it reinstalled. A folder it didn't install is never changed: if it already matches the commit exactly, it's taken over, otherwise it's left alone. Links and junctions are never followed or removed.
- **Publishing to the Steam Workshop.** When you publish a mod from the game, HOOD rewrites the installed `mod.json`: it adds the item's `workshop_id`, may change the tags, and reformats the file. The sync doesn't count that as a hand edit. When it updates the mod, it keeps the installed `workshop_id` (it never overwrites or drops one) and the tags the game set, unless the repo changed the tags too. It won't delete a mod that has left the repo while its installed `mod.json` holds a `workshop_id`. If the installed `workshop_id` is missing from the repo's `mod.json`, or differs from it, the sync says so: copy it into the repo's `mod.json` (with a version bump) so a fresh install keeps it.
- **Where.** `%APPDATA%\Godot\app_userdata\HOOD\mods`, or the folder in the `HOOD_MODS_DIR` environment variable, or `--mods-dir <folder>`.

**Sync on every commit.** The hooks in `.githooks/` (`post-commit`, `post-merge`, `post-checkout`) run the sync quietly: its output goes to `.git/hood-mods-sync.log`, and only a problem prints a line. Turn them on once per clone, from the checkout you play from:

```
git config core.hooksPath .githooks
git config hoodmods.syncCheckout "$(git rev-parse --show-toplevel)"
```

The hooks sync only from the checkout named in `hoodmods.syncCheckout`, only while it is on `main`, and never from a linked worktree (`git worktree add`), so work on other branches and in worktrees never reaches the game. To turn them off: `git config --unset core.hooksPath`.

If the game is running during a sync, restart it to pick up the changes. A new mod still has to be turned on in **MODS**, like any other.

## Versions and changelogs

When you change anything in a mod (code, manifest, images):
1. bump `version` in its `mod.json`: minor (`1.0.0` → `1.1.0`) for new features or behavior changes, patch (`1.1.0` → `1.1.1`) for fixes;
2. add a `## <version>` entry at the top of its `CHANGELOG.md`.

`check_mods.py` enforces both. Changelog-only edits don't need a bump.

## Release

```
python tools/check_mods.py
python -m unittest discover -s tests
python tools/package.py
```

`package.py` builds `dist/<id>-<version>.zip` for each mod from the committed files. It refuses a mod with uncommitted changes, an `id` that differs from its folder name, or files the game never allows (`override.cfg`, `project.godot`, native libraries). Attach the zips to a GitHub release:

```
gh release create v1.0.0 dist/*.zip --title "v1.0.0"
```

## Graffiti images

```
python tools/make_tag.py drip_graffiti/replace/assets/Community/Graffiti/tuffd.png
python tools/make_tag.py chrome_graffiti/replace/assets/Community/Graffiti/tuffd.png --style chrome
python tools/make_tag.py neon_graffiti/replace/assets/Community/Graffiti/tuffd.png --style neon
```

`--style` picks the colours. The shape, drips and speckle are the same in every style. To add a style:
1. add it to `STYLES` in `tools/make_tag.py`;
2. make a new client mod with the image;
3. list the mod and its style in `tools/graffiti_styles.json`;
4. add its image to `TAGS` in `tools/make_preview.py` and rerun it.

The default font path is `C:/Windows/Fonts/impact.ttf`; elsewhere, pass `--font /path/to/impact.ttf`.

## HOOD's mod format (0.14.38)

These notes come from studying the game's built-in loader. They are not official documentation.

**Where mods are read from**, in this order:
1. a `mods` folder next to `HOOD.exe` (if you create one);
2. `%APPDATA%\Godot\app_userdata\HOOD\mods`;
3. `--mods-dir=` folders;
4. subscribed Steam Workshop items.

A mod can be a folder with a `mod.json` (up to two folders deep inside a download folder), a `.zip` of such a folder, or a `.pck`/`.zip` pack that holds `mods/<id>/mod.json`.

**`mod.json`** is a JSON object of at most 64 KB. Unknown fields are ignored.

| Field | Notes |
| --- | --- |
| `id` | Required. 2 to 40 characters of `a-z`, `0-9`, `_`. Upper case becomes lower case; spaces, `-` and `.` become `_`. |
| `name` | At most 64 characters (defaults to the id). |
| `version` | Text, at most 32 characters (default `1.0`). |
| `author`, `description` | Text: at most 64 and 2000 characters. |
| `kind` | `"client"` (only changes this PC) or `"gameplay"` (must match the host's in co-op). Default `client`. |
| `entry` | A `.gd` script inside the mod. If left out, `main.gd` is used when the mod has one. |
| `mod_api` | Integer. The current API is `1`. A mod made for a newer API is refused. |
| `game_version` | Optional text. |
| `tags` | Workshop tags: UI, Items, Weapons, Vehicles, Characters, Clothing, World, Audio, Visuals, Quality of Life, Translations. |
| `workshop_id` | Optional. The mod's Steam Workshop item, a whole number. The game adds it when you publish; keep it in the repo so publishing again updates that item instead of making a new one. |
| `dependencies`, `requires_features`, `priority`, `permissions`, `patches` | Optional. |

**Replacing game files.** A file under `replace/<game path>` is used instead of the game's file at that path. For example, `replace/assets/Community/Graffiti/tuffd.png` replaces `res://assets/Community/Graffiti/tuffd.png`. Plain `.png`, `.ogg` and so on are imported automatically. Replacing a `.gd`, `.tscn`, `.tres` or `.res` makes the mod gameplay. Replacements apply after a restart.

**Code.** The entry script must extend `Node`. The loader adds it as a node and calls `_mod_init(hood, mod)`. `hood` is the modding API, and `mod` is the manifest plus `_dir` (the mod's folder). An optional `_mod_settings(box, hood)` adds a settings card in the MODS window.

API calls these mods use:
- `hood.items.derive(base_id: StringName, new_id: StringName, props: Dictionary, mod_id: String)` copies an item. A `"*1.6"` value multiplies the base item's value.
- `hood.weapons.give_and_equip(id: StringName, ammo: int)`: host only.
- `hood.ui.toast(text: String, kind: int)`: 0 info, 1 good, 2 warn, 3 error.
- `hood.player_ready`: a signal, emitted when the local player spawns.
- `hood.log_info(msg, mod_id)`: writes to `mods_log.txt`.

Other API areas: `hood.vehicles`, `hood.phone`, `hood.quests`, `hood.jobs`, `hood.world`, `hood.assets`, `hood.net`.

Custom Graffiti finds graffiti by the texture's game path (`res://assets/Community/Graffiti/<design>.png`) in decals, `Sprite3D`s and mesh or shader materials, and swaps in the player's art on copies. Custom Liveries uses plain Godot instead of `hood.vehicles`. It treats any `VehicleBody3D`, or any node in a `vehicle`, `vehicles`, `car` or `cars` group, as a vehicle, and it changes only its own copies of the vehicle's materials.

**Safety.** The game scans every mod's files. A mod that runs code or replaces game files needs the player's OK. Native code, `override.cfg` and `project.godot` are never allowed. `--no-mods` starts the game without mods.
