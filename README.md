# HOOD Mods by TM

Four small mods for [HOOD](https://store.steampowered.com/app/5165390/HOOD/), built for the game's own mod loader (game 0.14.38, mod API 1).

> Unofficial fan mods. HOOD and everything in it belong to AOZ. This repository contains only original files: no game files, scripts or assets from `HOOD.pck` are included.

| Mod | Kind | What it does |
| --- | --- | --- |
| [`tm_graffiti`](tm_graffiti/) | client (visual only) | Replaces the `tuffd` community graffiti with a bright, drippy **TM** tag. It shows on the walls of Curb Kings skate shop, the pawn shop and the laundromat, and in the random street graffiti pool. |
| [`tm_graffiti_chrome`](tm_graffiti_chrome/) | client (visual only) | The same TM tag in **chrome**: a silver fill, hot-magenta drips and a deep purple shadow, in the same places. It's an alternative to `tm_graffiti`: turn on only one of the two, because both replace the same image. |
| [`tm_street_sweeper`](tm_street_sweeper/) | gameplay | Adds the **Street Sweeper**, a shotgun variant with 40 damage per pellet (base 25), a 12-shell magazine (base 6) and a faster pump (0.7 s, base 0.95 s). When you spawn in as host or in single player, you get one plus 24 shells, unless you already have one. Its settings card in the MODS window turns the gift off or sets the shell count (0 to 60). |
| [`tm_arsenal`](tm_arsenal/) | gameplay | Adds two upgraded guns. The **Corner Piece** is a pistol with 1.25x damage, a double magazine and a 20% faster trigger. The **Block Party** is a drum-fed rifle with 1.15x damage, a double magazine and a 10% slower rate. Stats are multipliers on the game's own pistol and rifle. When you spawn in as host or in single player, you get each one you don't already own (pistol with 36 rounds, rifle with 60). The settings card turns each gift on or off. |

## Install

1. Copy a mod's folder (for example `tm_graffiti/`) into
   `%APPDATA%\Godot\app_userdata\HOOD\mods\`. The title screen's **MODS > OPEN MODS FOLDER** button opens this folder.
2. Start HOOD, open **MODS** and turn the mod on.
3. If the game asks you to restart, restart. The graffiti mods replace a game file, so they need a restart. Turn on only one graffiti mod at a time.
4. TM Street Sweeper and TM Arsenal run code, so the game asks you to allow each one the first time.

If a mod doesn't load, the reason shows in the MODS window and in `%APPDATA%\Godot\app_userdata\HOOD\mods_log.txt`.

To uninstall a mod, delete its folder.

### Co-op

`tm_street_sweeper` is a gameplay mod: everyone in a session needs it turned on, and the lobby checks this. Only the host gets the gun automatically, so only the host's gift settings matter. They are saved in `%APPDATA%\Godot\app_userdata\HOOD\mod_settings\tm_street_sweeper.cfg`. `tm_arsenal` works the same way, with its settings in `tm_arsenal.cfg`. `tm_graffiti` is client-only and only changes your own screen.

### Known limitation

The game's animated first-person arms only work for its own guns (pistol, shotgun, rifle). In first person, the Street Sweeper shows the held shotgun model rather than the animated shotgun arms. It fires, reloads and uses ammo exactly like a shotgun with the stats above. The Arsenal's Corner Piece and Block Party work the same way: they show the held pistol and rifle models in first person.

TM Arsenal derives from the game's `pistol` and `rifle` items. If a game update renames either one, that weapon doesn't load: the MODS window shows an error toast naming it, the other weapon still works, and the reason is in `mods_log.txt`.

## Rebuilding the graffiti images

```
pip install pillow
python tools/make_tag.py tm_graffiti/replace/assets/Community/Graffiti/tuffd.png
python tools/make_tag.py tm_graffiti_chrome/replace/assets/Community/Graffiti/tuffd.png --style chrome
```

`--style` picks the colours (`classic`, the default, or `chrome`). The shape, drips and speckle are the same in every style. To add a style, add an entry to `STYLES` in `tools/make_tag.py`, make a new client mod with the image, and list the mod and its style in `tools/graffiti_styles.json`. The script needs the Impact font. By default it reads `C:/Windows/Fonts/impact.ttf`; elsewhere, pass the font's path with `--font /path/to/impact.ttf`. Its output must stay 1024x1024, the size of the image it replaces.

## Checking

```
python tools/check_mods.py
```

This checks each `mod.json` against the loader's rules (below), that every mod's graffiti image is 1024x1024 RGBA and matches `make_tag.py` with that mod's style from `tools/graffiti_styles.json` exactly (every RGBA byte), and that the GDScript parses. It exits 1 on any problem. The image checks need Pillow and the Impact font, and the script check needs `godot` (4.x) on PATH. Checks that can't run are reported as `SKIP`. Run it before releasing.

## Tests

```
python -m unittest discover -s tests
```

This runs everything under `tests/` with the standard library's `unittest`: packaging and checker tests, plus the Street Sweeper and Arsenal tests. Those run each mod's `main.gd` in headless Godot against a fake `hood` API, take about 30 seconds each, and are skipped if `godot` (4.x) is not on PATH (set `GODOT` to point at it otherwise). To run one file, use, for example, `python -m unittest discover -s tests -p test_package.py`.

## Versions and changelogs

Each mod has a `CHANGELOG.md` in its folder, which ships inside its zip. When you change anything in a mod (code, manifest, images), bump `version` in its `mod.json` and add a `## <version>` entry at the top of its changelog. `tools/check_mods.py` enforces both rules. It fails if the changelog has no entry for the current version, and it fails if any file in the mod changed after the commit that set the current version. Changelog-only edits don't need a bump. Use a minor bump (1.0.0 -> 1.1.0) for new features or behavior changes and a patch bump (1.1.0 -> 1.1.1) for fixes.

## Releasing

```
python tools/check_mods.py
python -m unittest discover -s tests
python tools/package.py
```

This builds `dist/<id>-<version>.zip` for each mod (the version comes from its `mod.json`). Each zip holds the mod folder with only its git-tracked files, so players can drop it straight into the mods folder. The script refuses to build a mod that has uncommitted changes, an `id` that differs from its folder name, or files the game never allows (`override.cfg`, `project.godot`, native libraries). `dist/` is git-ignored. Attach the zips to a GitHub release, for example:

```
gh release create v1.0.0 dist/*.zip --title "v1.0.0"
```

## HOOD's mod format (0.14.38), in short

These notes are from studying the game's built-in loader. They are not official documentation.

**Where mods are read from.** Sources are scanned in this order:
- a `mods` folder next to `HOOD.exe` (only if you create it)
- `%APPDATA%\Godot\app_userdata\HOOD\mods`
- `--mods-dir=` folders
- subscribed Steam Workshop items

A mod can be:
- a folder with a `mod.json` (it can also sit up to two folders deep inside a download folder)
- a `.zip` of such a folder
- a `.pck`/`.zip` pack that holds `mods/<id>/mod.json`

**`mod.json`** (JSON object, at most 64 KB; unknown fields are ignored)

| Field | Notes |
| --- | --- |
| `id` | Required. 2 to 40 characters of `a-z`, `0-9`, `_`. Upper case becomes lower case; spaces, `-` and `.` become `_`. |
| `name` | At most 64 characters (defaults to the id). |
| `version` | Text, at most 32 characters (default `1.0`). |
| `author`, `description` | Text; at most 64 and 2000 characters. |
| `kind` | `"client"` (only changes this PC) or `"gameplay"` (must match the host's in co-op). Default `client`. |
| `entry` | A `.gd` script inside the mod. If left out, `main.gd` is used when the mod has one. |
| `mod_api` | Integer. The current API is `1`. A mod made for a newer API is refused. |
| `game_version` | Optional text. |
| `tags` | Workshop tags. Allowed: UI, Items, Weapons, Vehicles, Characters, Clothing, World, Audio, Visuals, Quality of Life, Translations. |
| `dependencies`, `requires_features`, `priority`, `permissions`, `patches`, `workshop_id` | Optional. |

**Replacing game files.** Files under `replace/<game path>` are used instead of the game's file at that path. For example, `replace/assets/Community/Graffiti/tuffd.png` replaces `res://assets/Community/Graffiti/tuffd.png`. A plain `.png`, `.ogg` and so on is imported automatically. Replacing `.gd`, `.tscn`, `.tres` or `.res` files makes a mod gameplay. Replacements apply after a restart.

**Code.** The entry script must extend `Node`. The loader adds it as a node and calls `_mod_init(hood, mod)`:
- `hood` is the modding API.
- `mod` is the manifest, plus `_dir` (the mod's folder).

An optional `_mod_settings(box, hood)` adds a settings card in the MODS window.

API calls used by `tm_street_sweeper`:
- `hood.items.derive(base_id: StringName, new_id: StringName, props: Dictionary, mod_id: String)` copies an item. A `"*1.6"` value multiplies the base item's value.
- `hood.weapons.give_and_equip(id: StringName, ammo: int)` is host only.
- `hood.ui.toast(text: String, kind: int)` shows a toast: 0 info, 1 good, 2 warn, 3 error.
- `hood.player_ready` is a signal, emitted when the local player spawns.
- `hood.log_info(msg, mod_id)` writes to `mods_log.txt`.

Other API areas: `hood.vehicles`, `hood.phone`, `hood.quests`, `hood.jobs`, `hood.world`, `hood.assets`, `hood.net`.

**Safety.** The game scans every mod's files. A mod that runs code or replaces game files needs the player's OK. Native code, `override.cfg` and `project.godot` are never allowed. `--no-mods` starts the game without mods.

## License

MIT. See [LICENSE](LICENSE). This covers only the files in this repository, not HOOD.
