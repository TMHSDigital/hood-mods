# HOOD Mods

[![CI](https://github.com/TMHSDigital/hood-mods/actions/workflows/ci.yml/badge.svg)](https://github.com/TMHSDigital/hood-mods/actions/workflows/ci.yml)

Ten mods for [HOOD](https://store.steampowered.com/app/5165390/HOOD/), made for the game's built-in mod loader. They add new guns, your own graffiti, paint jobs you design yourself, colour grading and a speedometer.

| Mod | Type | What it adds |
| --- | --- | --- |
| [Custom Liveries](#custom-liveries) | Visual | Paint your own vehicle skins and colours. |
| [Custom Graffiti](#custom-graffiti) | Visual | Put your own art on the town's graffiti walls. |
| [Street Sweeper](#street-sweeper) | Gameplay | A harder-hitting shotgun with a 12-shell magazine. |
| [Street Arsenal](#street-arsenal) | Gameplay | An upgraded pistol and an upgraded rifle. |
| [Back Alley](#back-alley) | Gameplay | A fast-firing machine pistol and a hard-hitting marksman rifle. |
| [Street Grade](#street-grade) | Visual | Colour-grading presets for the whole picture, from punchy to noir. |
| [Dash Speedo](#dash-speedo) | Interface | A small speedometer while you drive. |
| [Drip Graffiti](#drip-chrome-and-neon-graffiti) | Visual | A bright, drippy graffiti tag on walls around town. |
| [Chrome Graffiti](#drip-chrome-and-neon-graffiti) | Visual | The same tag in chrome. |
| [Neon Graffiti](#drip-chrome-and-neon-graffiti) | Visual | The same tag in glowing neon. |

Built for HOOD 0.14.38 (mod API 1).

> These are unofficial fan mods. HOOD and everything in it belong to AOZ. This repository holds only original work: no files, scripts or art from the game are included.

## Contents

- [Install](#install)
- [The mods](#the-mods)
- [Playing co-op](#playing-co-op)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [For modders](#for-modders)
- [License](#license)

## Install

1. **Download the mods.** On this page, click **Code > Download ZIP**, then unzip it anywhere.
2. **Open your mods folder.** Start HOOD and click **MODS > OPEN MODS FOLDER** on the title screen. (It's `%APPDATA%\Godot\app_userdata\HOOD\mods`.)
3. **Copy in the mods you want.** Copy each mod's folder (for example `street_sweeper`) from the download into the mods folder. Copy the whole folder, not just the files inside it.
4. **Turn them on.** Back in HOOD, open **MODS** and switch the mods on.
5. **Allow and restart when asked.**
   - Mods that run code (Custom Liveries, Custom Graffiti, Street Sweeper, Street Arsenal, Back Alley, Street Grade, Dash Speedo) ask for your permission the first time.
   - The graffiti mods change a game image, so the game asks you to restart.

## The mods

### Custom Liveries

Design your own paint jobs. Each vehicle model can have its own skin, and every car of that model on your screen uses it.

**Paint a skin:**

1. Turn the mod on and drive (or walk) past the vehicles you want to paint. The first time the mod sees a vehicle model, it saves a paint template of each of its parts.
2. Open the liveries folder: **MODS > Custom Liveries > Open liveries folder**. (It's `%APPDATA%\Godot\app_userdata\HOOD\liveries`.)
3. Look in `_templates`. There's a folder for each vehicle model, with one PNG per paintable part. The body is usually the largest image.
4. Make a folder for that vehicle in `liveries` with the same name, and copy the template you want to paint into it. Keep the file name.

   ```
   liveries/
     _templates/sedan/Body_s0.png   <- the original, leave it alone
     sedan/Body_s0.png              <- your copy: paint this one
   ```

5. Paint over your copy in any image editor (Paint.NET, GIMP, Photoshop, Krita…) and save it as PNG. Keep the same size and layout, so your design lines up with the car.
6. Save the file. The paint updates in game within a second, so you can keep the game and your editor open side by side and tweak as you go.

**A plain colour instead of a skin:** next to where the skin would go, create a text file named after the part, ending in `.color`, and put a colour code in it:

| File `liveries/sedan/Body_s0.color` contains | Result |
| --- | --- |
| `#1e90ff` | Tints the part blue and keeps its details (dirt, panel lines, decals). |
| `#1e90ff flat` | Paints the part solid blue. |

If a part has both a skin and a colour file, the skin wins. To go back to the original paint, delete your file.

**Settings:** turn liveries on or off, turn template saving on or off, turn live updates on or off, open the folder, or reload everything by hand.

**Good to know:**
- Liveries only change your own screen. Other players see the normal paint unless they have the same files.
- Images can be up to 4096 x 4096. Anything that can't be read shows a warning and keeps the original paint. The reason is in `mods_log.txt`.

### Custom Graffiti

Replace any of the town's graffiti with your own art, with no restart needed.

1. Turn the mod on and walk around town. Each graffiti design you pass is saved in `_originals`, so you can see its name and size.
2. Open the graffiti folder: **MODS > Custom Graffiti > Open graffiti folder**. (It's `%APPDATA%\Godot\app_userdata\HOOD\graffiti`.)
3. Make your art as a PNG with a transparent background, the same size as the original (or at least the same shape, so it doesn't stretch).
4. Save it in the graffiti folder, named after the design it replaces:

   ```
   graffiti/
     _originals/tuffd.png   <- the game's design, for reference
     tuffd.png              <- your art: replaces "tuffd" everywhere it appears
     _everywhere.png        <- optional: your art on every other design
   ```

5. The walls update within a second of saving. Delete your file to bring the original back.

**Settings:** turn your graffiti on or off, turn saving originals on or off, turn live updates on or off, open the folder, or reload by hand.

Custom Graffiti only changes your own screen, and it works alongside the graffiti mods below: your art wins where you have some.

### Street Sweeper

A sawn-down pump shotgun that hits harder and holds twice the shells:

| | Street Sweeper | Game's shotgun |
| --- | --- | --- |
| Damage per pellet | 40 | 25 |
| Magazine | 12 | 6 |
| Pump time | 0.7 s | 0.95 s |

When you spawn in as host or in single player, you get one with 24 shells, unless you already have one. In the mod's settings you can turn this gift off or choose 0 to 60 starting shells.

### Street Arsenal

Two upgraded guns, built on the game's own pistol and rifle:

| | Corner Piece (pistol) | Block Party (rifle) |
| --- | --- | --- |
| Damage | 1.25x | 1.15x |
| Magazine | 2x | 2x (drum) |
| Fire rate | 20% faster | 10% slower |
| Spawn gift | 36 rounds | 60 rounds |

When you spawn in as host or in single player, you get each one you don't already own. The mod's settings have a toggle for each gun. If a game update renames the base pistol or rifle, that one gun doesn't load (you'll see a message naming it), and the other still works.

### Back Alley

Two guns that trade one strength for another, built on the game's own pistol and rifle:

| | Buzzcut (machine pistol) | Long Haul (marksman rifle) |
| --- | --- | --- |
| Damage | 0.7x | 2.2x |
| Magazine | 2.5x | 0.5x |
| Fire rate | about 2.2x as fast | half as fast |
| Spawn gift | 60 rounds | 30 rounds |

The Buzzcut hits lighter but empties a long mag fast. The Long Haul hits more than twice as hard per shot, with half the mag and a slow trigger.

When you spawn in as host or in single player, you get each one you don't already own. The mod's settings have a toggle for each gun. If a game update renames the base pistol or rifle, that one gun doesn't load (you'll see a message naming it), and the other still works.

### Street Grade

Give the whole game a new look. Pick a preset in **MODS > Street Grade**, and the picture changes right away, with no restart.

| Preset | Look | Brightness | Contrast | Saturation | Tint |
| --- | --- | --- | --- | --- | --- |
| Off | The game's own look | – | – | – | – |
| Vivid | Punchy colour | +4% | +15% | +45% | none |
| Noir | Near black and white, hard shadows | −4% | +40% | almost none | none |
| Sunset | Warm, a little brighter, soft | +8% | −8% | +12% | warm orange |
| Night Neon | Cool, saturated, a little darker | −12% | +12% | +35% | cool blue |

The **Intensity** slider (0 to 100%) blends from the game's look to the preset, so you can go subtle. At 0%, or on Off, the game's own look is back exactly. It's also put back when you turn the mod off.

**Settings:** pick a preset and set its intensity. The mod starts on Vivid at 100%.

**Good to know:**
- Street Grade only changes your own screen.
- It grades the 3D picture through the game's environment settings. The HUD, menus and phone aren't changed.
- If the game already uses its own colour correction somewhere, that wins over the warm or cool tint there. Brightness, contrast and saturation still change.
- If the game changes these same environment settings while you play (for example a day-night effect), Off puts back the values from when Street Grade first graded that scene. Reloading the area or restarting brings the game's current ones back.

### Dash Speedo

A small speedometer in a corner of your screen while you drive. It hides when you get out.

**Settings:** turn it on or off, switch between km/h and mph, and choose the corner: top left, top right, bottom left or bottom right. Changes apply right away.

**Good to know:**
- It only changes your own screen.
- It updates ten times a second, so it costs almost nothing.
- The game doesn't tell mods which car you're in, so the mod works it out. It trusts a car that names you as its driver. Otherwise it picks the car your camera is mounted in or following. A car you're standing next to, or one driving past you, doesn't count. Shortly after you get out, it can sometimes keep showing **0 km/h** until you walk away or the camera moves.

### Drip, Chrome and Neon Graffiti

All three replace the same community graffiti design with a hand-styled tag. It shows on the walls of the Curb Kings skate shop, the pawn shop and the laundromat, and in the random street graffiti pool.

![Drip Graffiti (left), Chrome Graffiti (middle) and Neon Graffiti (right) on a brick wall](docs/images/graffiti-preview.png)

*Left: Drip Graffiti (hot pink to yellow fill, cyan drips). Middle: Chrome Graffiti (silver fill, hot-magenta drips). Right: Neon Graffiti (electric blue to violet fill, acid-green drips).*

Turn on **only one** of the three, because they all replace the same image.

## Playing co-op

| Mod | Everyone needs it? | Notes |
| --- | --- | --- |
| Street Sweeper, Street Arsenal, Back Alley | **Yes.** The lobby checks this. | Only the host gets the guns on spawn, so only the host's gift settings count. |
| Custom Liveries, Custom Graffiti, Street Grade, Dash Speedo, the graffiti mods | No | They only change your own screen. |

## Troubleshooting

- **A mod doesn't show up.** Make sure you copied the mod's folder itself, so the mods folder contains `street_sweeper/mod.json`, not just `mod.json`.
- **A mod doesn't load.** The reason is shown in the MODS window and written to `%APPDATA%\Godot\app_userdata\HOOD\mods_log.txt`.
- **The graffiti didn't change.** For Drip, Chrome or Neon Graffiti, restart the game after turning the mod on, and turn on only one of them. For Custom Graffiti, check that your file is named exactly like the design in `_originals` (for example `tuffd.png`).
- **My livery doesn't show.** Check that the folder and file names match the template exactly (`liveries/<vehicle>/<part>.png`), then click **Reload liveries**. Any problem with the file is shown as a warning.
- **In first person, the new guns look like the normal ones.** That's expected. The game's animated first-person arms only work with its own guns, so the new guns show the held model instead. They fire, reload and use ammo normally.
- **Start without any mods:** launch HOOD with `--no-mods`.

## Uninstall

Delete the mod's folder from the mods folder. Custom Liveries and Custom Graffiti keep your files in the `liveries` and `graffiti` folders; delete those too if you don't want them.

## For modders

Tools, tests, the release process and notes on HOOD's mod format are in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). To contribute, see [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem, see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE), © TMHSDigital. The license covers the files in this repository only, not HOOD.
