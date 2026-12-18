# HOOD Mods

[![CI](https://github.com/TMHSDigital/hood-mods/actions/workflows/ci.yml/badge.svg)](https://github.com/TMHSDigital/hood-mods/actions/workflows/ci.yml)

Thirty-five mods for [HOOD](https://store.steampowered.com/app/5165390/HOOD/), made for the game's built-in mod loader. They add a thunderstorm on the title screen, a cinematic drone shot when you spawn, a sonar pulse that sweeps the city, fireworks over the roofs, lightning storms, the northern lights, echoes off the walls, a rush of speed when you go fast, slow motion, new guns, your own graffiti, paint jobs you design yourself, car tricks like nitro, hydraulics, flipping back over and cruise control, stunt ramps, colour grading, rain, light trails, handling presets, a field-of-view setting, a speedometer, a compass, a crosshair, a screenshot key and a volume mixer.

| Mod | Type | What it adds |
| --- | --- | --- |
| [Custom Liveries](#custom-liveries) | Visual | Paint your own vehicle skins and colours. |
| [Custom Graffiti](#custom-graffiti) | Visual | Put your own art on the town's graffiti walls. |
| [Street Sweeper](#street-sweeper) | Gameplay | A harder-hitting shotgun with a 12-shell magazine. |
| [Street Arsenal](#street-arsenal) | Gameplay | An upgraded pistol and an upgraded rifle. |
| [Back Alley](#back-alley) | Gameplay | A fast-firing machine pistol and a hard-hitting marksman rifle. |
| [Doorman](#doorman) | Gameplay | A sawed-off double-barrel: two shells that hit very hard up close. |
| [Street Tune](#street-tune) | Gameplay | Handling presets for every car, from grippy to drifty. |
| [Street Nitro](#street-nitro) | Gameplay | Hold a key while you drive for a nitro boost from a refilling tank. |
| [Street Hop](#street-hop) | Gameplay | Lowrider-style hydraulics: tap a key while you drive and the car bounces. |
| [Street Flip](#street-flip) | Gameplay | Press a key to put your car back on its wheels when it ends up on its roof or side. |
| [Street Cruise](#street-cruise) | Gameplay | Cruise control: press a key while you drive and the car holds its speed. |
| [Street Ramps](#street-ramps) | Gameplay | Press a key to drop a striped stunt ramp ahead of you. |
| [Street Gravity](#street-gravity) | Gameplay | Light, Moon, Heavy or custom gravity for the whole world. |
| [Bullet Time](#bullet-time) | Gameplay | Hold a key to slow the whole world down, sound and all, in single player. |
| [Street Grade](#street-grade) | Visual | Colour-grading presets for the whole picture, from punchy to noir. |
| [Street Glow](#street-glow) | Visual | Neon underglow under the car you're driving, or under every car. |
| [Street Rain](#street-rain) | Visual | Client-side rain from drizzle to storm, with an optional light haze. |
| [Street Trails](#street-trails) | Visual | Glowing light trails behind cars, like tail lights in a long-exposure photo. |
| [Street FOV](#street-fov) | Visual | Your own field of view on foot and in a car, with an optional speed kick. |
| [Title Storm](#title-storm) | Visual | A thunderstorm on the title screen: lightning, thunder, rain and a neon sign. |
| [Grand Entrance](#grand-entrance) | Visual | A cinematic drone shot that sweeps down from the sky into your eyes when you join a game. |
| [Street Scan](#street-scan) | Visual | Press a key and a sonar pulse of light sweeps across the whole city. |
| [Sky Show](#sky-show) | Visual | Fireworks over the city at night, and a key to launch your own. |
| [Street Rush](#street-rush) | Visual | Speed lines, zoom blur, camera tremble and wind roar when you go fast. |
| [Street Storm](#street-storm) | Visual | Lightning bolts across the city with thunder, and a key to strike what you look at. |
| [Street Aurora](#street-aurora) | Visual | The northern lights, stars and shooting stars over the city at night. |
| [Dash Speedo](#dash-speedo) | Interface | A small speedometer while you drive. |
| [Street Compass](#street-compass) | Interface | A compass strip that turns with the camera. |
| [Street Shots](#street-shots) | Interface | A screenshot key that saves PNGs, with the HUD hidden if you like. |
| [Street Crosshair](#street-crosshair) | Interface | Your own crosshair in the middle of the screen, with a live preview. |
| [Street Mix](#street-mix) | Audio | A volume slider for each of the game's sound channels, and mute in the background. |
| [Street Echo](#street-echo) | Audio | Reverb and echoes that change with the walls around you. |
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
   - Mods that run code (Custom Liveries, Custom Graffiti, Street Sweeper, Street Arsenal, Back Alley, Doorman, Street Tune, Street Nitro, Street Hop, Street Flip, Street Cruise, Street Ramps, Street Gravity, Bullet Time, Street Grade, Street Glow, Street Rain, Street Trails, Street FOV, Title Storm, Grand Entrance, Street Scan, Sky Show, Street Rush, Street Storm, Street Aurora, Dash Speedo, Street Compass, Street Shots, Street Crosshair, Street Mix, Street Echo) ask for your permission the first time.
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

### Doorman

A sawed-off double-barrel built on the game's shotgun. Where Street Sweeper is a 12-shell pump, the Doorman is two big hits up close:

| | Doorman | Game's shotgun |
| --- | --- | --- |
| Damage per pellet | 2.4x (60) | 25 |
| Magazine | 2 | 6 |
| Time between shots | about 0.29 s | 0.95 s |
| Spread | 1.6x wider | – |
| Range | 0.6x | – |
| Reload | 0.6x as long | – |
| Spawn gift | 16 shells | – |

When you spawn in as host or in single player, you get one if you don't already own one. It waits for your saved inventory to load first, so a slow load doesn't give you a second gun. The mod's settings turn the gift on or off and set the starting shells (0 to 60). It uses normal shotgun shells.

**Good to know:** the spread, range and reload changes rely on stat names the game hasn't documented. If the game refuses them, the Doorman still loads with its damage, magazine and fire-rate changes, and says so in `mods_log.txt`. If the gun can't be made at all, you get an error message and no gun.

### Street Tune

Handling presets for every vehicle. Pick one in **MODS > Street Tune**. It changes right away, also for cars that show up later.

| Preset | Feel |
| --- | --- |
| Stock | The game's own handling. |
| Grip | Much more tyre grip, stronger brakes, firmer suspension, less body roll. |
| Drift | A loose rear end, more engine power, softer suspension. |
| Heavy | About 1.6x the weight, with stronger springs, engine and brakes to carry it. |
| Street Racer (default) | Lighter, about 1.5x the engine power, stronger brakes, more grip, stiff suspension. |

**Settings:** the preset, and an **Intensity** slider (0 to 100%) that blends from the game's handling to the preset.

**Good to know:**
- The game's original handling comes back exactly on Stock, at 0% and when you turn the mod off.
- Everyone in co-op needs the mod, and the preset isn't synced, so pick the same preset and intensity as the host.
- Presets feel stronger on some cars than others. Lower the intensity to soften them.
- A car whose own script sets power or braking on each wheel directly, or keeps its own top-speed limit, won't feel the full change there.

### Street Nitro

A nitro boost for your car. While you drive, hold the boost key (**Left Shift** by default) for an extra push forward. The push comes from a nitro tank: a full tank lasts about 4 seconds of boosting and refills in about 15 seconds when you let go. A small tank bar shows in the bottom-left corner while you drive and hides when you get out.

**Settings:** turn it on or off, pick the boost key (Left Shift, Left Ctrl, Left Alt, Caps Lock, N or B), set the **Boost strength** (10 to 100%), and choose whether the tank bar shows. Changes apply right away.

**Good to know:**
- The push only goes the way the car faces, never sideways or up. Heavy and light cars get the same kick.
- It's capped: the boost fades out from about 160 km/h and stops at about 215 km/h.
- When the tank runs dry, let go of the key before you can boost again.
- The key does nothing while you're typing in a text box, such as chat.
- The key doesn't replace any of the game's own bindings. If the game also uses your boost key, both happen, so pick a free one.
- The game doesn't tell mods which car you're in, so the mod works it out the same way Dash Speedo does. Very rarely, right after you get out, it can still count you as in the car for a moment.
- Everyone in co-op needs the mod. Each player boosts only the car they drive; whether a client's boost shows for others depends on how the game syncs cars.

### Street Hop

Lowrider-style hydraulics for your car. While you drive, tap the hop key (**H** by default) and the car bounces off the ground. Hold the key a moment longer for a bigger, charged hop: the hop fires when you let go, and holding for about a second makes it up to 1.6 times as strong.

**Settings:** turn it on or off, pick the hop key (H, J, K, G or Caps Lock), set the **Hop strength** (10 to 100%), and choose whether holding the key charges a bigger hop. Changes apply right away.

**Good to know:**
- The hop always goes straight up, never sideways, even on a slope. Heavy and light cars hop about the same height; very heavy vehicles hop less.
- It's capped: the biggest hop is under 3 m, and hops can't stack into a launch.
- The car can't hop in mid-air: at least one wheel has to be on the ground. After each hop the key rests for under a second.
- Space isn't offered because the game uses it. The key doesn't replace any of the game's own bindings: if the game also uses your hop key, both happen, so pick a free one.
- The key does nothing while you're typing in a text box, such as chat.
- The game doesn't tell mods which car you're in, so the mod works it out the same way Dash Speedo and Street Nitro do. Very rarely, right after you get out, it can still count you as in the car for a moment.
- Everyone in co-op needs the mod. Each player hops only the car they drive; whether a client's hop shows for others depends on how the game syncs cars.

### Street Flip

Put your car back on its wheels. When the car you drive ends up on its roof or its side (or stuck tilted over, like nose down in a ditch) and has nearly stopped, press the flip key (**Backspace** by default). The car is lifted a little and set upright, still facing the same way, with no speed or spin left.

**Settings:** turn it on or off, pick the flip key (Backspace, Insert, Home, End or Delete), and turn on **Auto flip**, which flips the car by itself once it has been upside down and still for a few seconds (2 to 15, 5 by default). Auto flip is off at first. Changes apply right away.

**Good to know:**
- It only flips a car that leans more than about 60 degrees, so a car tilted on a kerb or a bank is left alone.
- If the car is already upright or still moving faster than about 11 km/h, the key says so in a short message instead. After a flip it waits 3 seconds before it flips again.
- On foot the key does nothing, and it does nothing while you're typing in a text box, such as chat.
- The key doesn't replace any of the game's own bindings. If the game also uses your flip key, both happen, so pick a free one.
- The game doesn't tell mods which car you're in, so the mod works it out the same way Dash Speedo does. Only the car you drive is ever moved.
- Everyone in co-op needs the mod. Each player flips only the car they drive; whether a client's flip shows for others depends on how the game syncs cars.

### Street Cruise

Cruise control for your car. While you drive, press the cruise key (**C** by default) and the car holds the speed you're going, on flat roads and up and down hills. Hold the gas to pass, then let go and it eases back to the set speed. A short message tells you when cruise is set and when it turns off.

**Settings:** turn it on or off, pick the cruise key (C, V, L or Caps Lock), and set an optional **Top cruise speed** (None, 50, 80, 100 or 130 km/h). Changes apply right away.

**Good to know:**
- It won't set below about 10 km/h or while you're reversing, and it never holds more than about 215 km/h.
- It turns off when you press the key again, brake, get out, get stuck at under half the set speed for a second, or switch to another window.
- It pushes the car gently along the way it faces: it speeds the car up or slows it down only a little at a time, so it never jerks the car.
- The game doesn't tell mods its controls, so the mod treats W and Up as the gas and S, Down and Space as the brake. The car's own brake and reverse turn it off too.
- The key does nothing while you're typing in a text box, such as chat. It doesn't replace any of the game's own bindings: if the game also uses your cruise key, both happen, so pick a free one.
- The game doesn't tell mods which car you're in, so the mod works it out the same way Dash Speedo does.
- Everyone in co-op needs the mod. Each player cruises only the car they drive; whether a client's cruise shows for others depends on how the game syncs cars.

### Street Ramps

Stunt ramps on demand. Press the ramp key (**J** by default) and a striped yellow-and-black ramp appears on the ground ahead of you: 3 m ahead facing where you look when you're on foot, or 10 m ahead facing the way the car points when you drive. Press the clear key (**K** by default) to remove all your ramps.

**Settings:** turn it on or off, pick the ramp key (J, U, Y or Insert) and the clear key (K, L, P or Delete), the ramp **Size** (Small, Medium or Large), and how many ramps to keep (1 to 10, 3 by default). Placing one more removes the oldest. Changes apply right away.

**Good to know:**
- The ramps are built by the mod itself (no model files). They stand level, so on a hill one end may float a little or dip into the ground.
- If there's no ground where the ramp would go, a warning shows and nothing is placed.
- A new size applies to the next ramp; ramps already placed keep theirs.
- Turning the mod off removes your ramps, and so does loading a new area.
- The keys do nothing while you're typing in a text box, such as chat. R isn't offered. If the game also uses a key you pick, both happen, so pick a free one.
- Everyone in co-op needs the mod. Ramps are placed in your own game only, so other players don't see or hit them.

### Street Gravity

Changes how hard everything falls. Pick a gravity in **MODS > Street Gravity** and it applies right away, with no restart, also to scenes and areas that load later.

**Settings:**
- **Gravity**: Normal (the game's own, the default), Light (0.6x), Moon (0.17x), Heavy (1.6x) or Custom.
- **Custom**: a slider from 0.10x to 2.00x of the game's gravity. Moving it switches to Custom.

**Good to know:**
- It scales the gravity of the game's 3D physics worlds, the gravity setting that character scripts usually read, and zones that set their own gravity. Bodies, cars and dropped items all feel it.
- The game's gravity comes back exactly when you pick Normal or turn the mod off.
- A character script that saved the gravity when it loaded, or uses a fixed number, won't follow the setting until it loads again (for example after a scene change), or won't follow it at all. Objects that are asleep keep resting until something wakes them.
- Everyone in co-op needs the mod, and the setting isn't synced, so pick the same gravity as the host.

### Bullet Time

Slow the world down. Hold **Caps Lock** and everything eases into slow motion: cars, people, bullets and physics. The game's sound drops deep in pitch, the colour drains from the screen, a ripple rolls out from the middle, and a slow heartbeat thumps. Let go and the world speeds back up.

A thin meter at the bottom of the screen shows how much is left: **6 seconds** of slow motion from full. It refills by itself over 12 seconds once you stop, and bullet time ends on its own when the meter runs out.

**Settings:** pick the **key** (Caps Lock, B, V or a mouse side button), **Hold the key** or **Press to start and stop**, the **slowed speed** (10 to 60% of normal; 25% to start with), and turn **Slow the sound too** and the **Screen effect** on or off.

**Good to know:**
- Single player only. Time can't be slowed for just one player, so with other players in the session the key only shows a note, and if someone joins while it's on, it ends at once.
- It's a gameplay mod, so in co-op the lobby asks everyone to have it. Turn it off before you host or join if your friends don't have it.
- It only starts while you're playing, not in a menu or on the phone, and it ends as soon as the game pauses.
- Normal speed and sound come back exactly when it ends and when you turn the mod off. All its sounds are made by the mod; none come from the game.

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

### Street Glow

Neon underglow for cars. A coloured light sits under the car you're driving (or under every car) and lights up the road around it. It's sized from each car, so a small hatchback and a long van both get a glow that fits. Changes apply right away, also to cars that show up later.

**Settings:**
- **Underglow on**: switch the glow on or off.
- **Cars**: *Only the car I'm driving* or *Every car*.
- **Colour**: Cyan, Magenta, Lime, Amber, Red, or Custom with a colour picker.
- **Brightness**: 10 to 100%.
- **Slow pulse**: the glow slowly brightens and dims.

**Good to know:**
- It only changes your own screen. Other players don't see your glow.
- The mod only adds its own lights. It never changes the game's cars or materials, and every light is removed when you switch the glow or the mod off.
- To keep it light on your PC, at most 12 cars glow at once (the ones nearest the camera). The lights cast no shadows and fade out in the distance.
- "Only the car I'm driving" works out your car the same way as Dash Speedo, so the glow can take a moment to come on after you start driving.
- The light shines through the car's body, so its lower panels and wheels pick up some colour too.

### Street Rain

Make it rain on the streets. Pick the weather in **MODS > Street Rain**, and it starts right away, with no restart.

| Preset | Rain | Haze (at 100%) |
| --- | --- | --- |
| Off | None: a dry day | – |
| Drizzle | Light, slow, short drops | Very light |
| Rain | Steady rain | Light |
| Storm | Heavy, fast rain blown a little sideways | Thicker |

The **Density** slider (10 to 100%) sets how many drops fall and how thick the haze and wet look are.

**Settings:** pick the weather, set the density, and turn the **Light haze (fog)** and the **Wet look** (a slightly darker picture) on or off. The mod starts on Rain at 100%, with both on.

**Good to know:**
- Street Rain only changes your own screen. Other players don't see your rain.
- There's no rain sound.
- The rain follows your view everywhere, also through cutscenes, camera changes and new areas. It's kept light so it doesn't cost frame rate.
- The haze only changes the game's fog settings. The game's own fog comes back exactly when you pick Off, switch the haze off, or turn the mod off. Where the game already has fog, Street Rain only thickens and greys it a little.
- It works together with Street Grade: Street Grade changes the colours, Street Rain the fog, and neither undoes the other.
- If the game changes its fog while you play, Off puts back the values from when Street Rain first hazed that scene. Reloading the area or restarting brings the game's current ones back.

### Street Trails

Glowing light trails behind cars, like tail lights in a long-exposure photo. While a car drives faster than walking pace, two bright ribbons stream from its rear corners and slowly fade out. Changes apply right away, also to cars that show up later.

**Settings:**
- **Trails on**: switch the trails on or off.
- **Cars**: *Only the car I'm driving* or *Every car*.
- **Colour**: Red, Cyan, Magenta, Lime, Gold or Rainbow.
- **Length**: how long a trail lasts, 0.5 to 6 seconds.
- **Width**: 4 to 40 cm.

**Good to know:**
- It only changes your own screen. Other players don't see your trails.
- To keep it light on your PC, at most 8 cars have trails at once (the ones nearest the camera), each with at most 120 trail points.
- The mod never changes the game's cars, so it works next to Street Glow. Every trail is removed when you switch the trails or the mod off.
- A car that's teleported or respawned starts a fresh trail instead of drawing a long line across the map.
- "Only the car I'm driving" works out your car the same way as Street Glow.

### Street FOV

Your own field of view: one for on foot and one for driving, each from 50 to 110 degrees. An optional **Speed kick** widens the view a little as your car speeds up, and eases back as you slow down.

**Settings:** turn it on or off, the **On foot** and **In a car** sliders (75° and 80° by default), the speed kick on or off and its **Strength**, and **Reset** to go back to the defaults. Changes apply right away.

**Good to know:**
- It only changes your own screen.
- At 100% strength the speed kick adds up to 15°: it starts at about 20 km/h and is full from about 160 km/h. It's on at 50% by default.
- Turning the mod off puts the game's own field of view back exactly. If the game changes its field of view while you play, the mod takes that as the game's new value.
- The game doesn't tell mods which car you're in, so the mod works it out the same way Dash Speedo does.

### Title Storm

A thunderstorm on the title screen, the first thing you see when HOOD starts. As the monitor on the desk powers on, lightning strikes outside: the office flashes white, shadows jump across the walls, and thunder rolls a moment later. Rain hisses against the building, and a neon sign outside washes the room in colour, buzzing off now and then. The room's own lights are turned down so the storm carries the scene. More strikes follow every 7 to 16 seconds.

**Settings:** turn the **Lightning flashes**, the **Rain sound** and the **Darker room** on or off, set the **Thunder and rain volume**, pick the **Neon sign** colour (Magenta, Cyan, Amber or Off), and press **Strike now** to see a strike. The MODS window opens over the title screen, so every change shows right away behind it.

**Good to know:**
- Only the title screen changes, and only on your PC. Nothing changes in the game itself.
- The game's own lights come back exactly as soon as you start playing or turn the mod off.
- The thunder and rain are made by the mod; no sound files are used. They play on the game's sound-effects volume.

### Grand Entrance

Arrive like the opening of a film. When you join a game, the view starts high above the city, sweeps down on a curve while black letterbox bars slide in, shows a title card with the in-game time ("23:42 / NIGHT"), and lands right in your eyes with a deep boom, exactly where your own camera is looking. Move the mouse during the shot and it lands where you look.

Press any key, click or pad button to skip straight to the landing.

**Settings:** the **Shot length** (5, 8 or 12 seconds), when to **Play it** (each time you join a game, every time you spawn, also after dying, or only once after starting HOOD), and turn the **Title card** and the **Sound** on or off.

**Good to know:**
- The game's own camera is never moved: the shot uses a camera of the mod's own and hands back to the game's at the end. The HUD is hidden during the shot and comes back after.
- If the game switches cameras itself during the shot (you get in a car, a cutscene starts), the shot ends at once.
- Only your own screen changes.

### Street Scan

Press a key and a sonar pulse sweeps out across the whole city. A ring of light races outward from where you stand, over every street, wall, car and roof it reaches, with a fainter echo ring close behind and a glowing grid traced over every surface in its wake, then fades out in the distance. A sonar ping and its echoes play as it goes.

**Key:** X, unless the game already uses X; then the first of Z, G, N, mouse button 4 or mouse button 5 that the game leaves free. The settings card shows which one it is.

**Settings:** pick the **Key**, the **Colour** (Cyan, Magenta, Amber or Green) and the **Range** (150, 300 or 600 metres), and turn the **Grid lines** and the **Sonar sound** on or off.

**Good to know:**
- It works while you play (the mouse is captured), on foot or in a car, with a short pause between pulses.
- Only your own screen changes, so it works in co-op without the others having it.
- The pulse is drawn by the mod and the ping is made by the mod; no game files or sound files are used.

### Sky Show

Fireworks over the city. At night on the game's clock (20:00 to 05:00), shows go up around you: salvos of rockets climb from the streets with a whistle and a glowing trail, then burst high over the roofs as peonies, tilted rings, golden willows or crackling stars. Each burst lights up the buildings around it in its colour for a moment, and its boom arrives a moment late, as far away as it was. Press the key to launch one 120 metres ahead of you whenever you like.

**Key:** O, unless the game already uses O; then the first of I, T, mouse button 5 or mouse button 4 that the game leaves free.

**Settings:** pick when **Fireworks** go up (at night, day and night, or only when you press the key), the **Show size** (Calm, Festival or Grand finale), the **Launch key** and the **Volume**.

**Good to know:**
- If the mod can't find the game's clock, night shows go up at any hour.
- The fireworks are only in your own game: it works in co-op, but the other players don't see them.
- The rockets, sparks, flashes and sounds are all made by the mod.

### Street Rush

Feel the speed. Past a starting speed (70 km/h by default) the picture starts to rush: a zoom blur pulls the edges of the screen toward the middle, the colours split a little at the edges, white speed lines streak outward, the corners darken, the camera trembles and a wind roar rises. All of it grows with your speed and fades away as you slow down.

**Settings:** turn **Rush when I go fast**, the **Screen effect**, the **Speed lines**, the **Camera tremble** and the **Wind sound** on or off, and set where it **Starts** (40 to 120 km/h) and its **Strength**.

**Good to know:**
- It goes by how fast your view moves, so it works in any car, and also when you fall or fly fast. A respawn or teleport doesn't count.
- The camera tremble is a few centimetres and the camera is put back exactly when it calms down.
- Only your own screen changes, so it works in co-op.

### Street Storm

Lightning over the city. Bolts tear down out of the sky around you, from 60 metres to a kilometre away, and hit the roofs and streets they meet. Each one is a fresh branching bolt that flickers through two to four strokes. Every stroke lights the whole city from where it fell, with long shadows, a blue glow where it struck and a flash across the sky. The thunder comes as late as the strike was far: a tearing crack when it's close, a long roll when it's far.

Press the strike key and a bolt comes down on whatever you're looking at.

**Settings:** pick when it storms (**All the time**, **At night**, **When Street Rain's rain falls** or **Only when I press the key**), **How often** (Now and then, Stormy or Violent), the **Strike key**, the **Thunder volume**, and turn **Shadows from the flashes** on or off.

**Good to know:**
- The default key is **K**. If the game already uses K, it's the first of J, B, H, mouse button 5 or mouse button 4 that the game leaves free. The settings card shows which one it picked.
- The key works only while you're playing, not in menus. A bolt every second at most.
- Night is 20:00 to 05:00 on the game's clock. If the mod can't find the clock, "At night" storms go on at any hour.
- Turn off the shadows if the flashes make your frame rate dip.
- The storm is only in your own game: it works in co-op, but other players don't see it.

### Street Aurora

The northern lights over the city. At night curtains of light fade in over the roofs: green sheets with sharp lower edges and fine rays that rise into violet, folding and drifting slowly across the whole sky. Behind them is a field of twinkling stars, and every so often a shooting star streaks down. At dawn it all fades out again. Join a game at night and it's already up.

**Settings:** pick when it shows (**At night** or **Day and night**), the **Colours** (Classic green, Violet and pink, Crimson or Ice blue) and the **Brightness**, and turn the **Stars** and **Shooting stars** on or off.

**Good to know:**
- Night is 20:00 to 05:00 on the game's clock. If the mod can't find the clock, it shows at any hour.
- It's drawn behind the city, so buildings stand in front of it. By day it's faint against a bright sky.
- Only your own screen changes, so it works in co-op.

### Dash Speedo

A small speedometer in a corner of your screen while you drive. It hides when you get out.

**Settings:** turn it on or off, switch between km/h and mph, and choose the corner: top left, top right, bottom left or bottom right. Changes apply right away.

**Good to know:**
- It only changes your own screen.
- It updates ten times a second, so it costs almost nothing.
- The game doesn't tell mods which car you're in, so the mod works it out. It trusts a car that names you as its driver. Otherwise it picks the car your camera is mounted in or following. A car you're standing next to, or one driving past you, doesn't count. Shortly after you get out, it can sometimes keep showing **0 km/h** until you walk away or the camera moves.

### Street Compass

A compass strip at the top or bottom centre of your screen. N, NE, E, SE, S, SW, W and NW, with a small tick every 15°, scroll past as you turn the camera, and your heading in degrees (for example `045°`) shows underneath.

**Settings:** turn it on or off, put it at the top or bottom, and show or hide the degrees. Changes apply right away.

**Good to know:**
- It only changes your own screen, and it updates 20 times a second.
- The game has no real north, so the compass uses a fixed direction of its own as north. It's the same for every player who has the mod, so you can use it to give directions, but it won't match any map in the game.
- It follows the camera, not your character, and hides when there's no 3D camera.

### Street Shots

A screenshot key. Press **F9** and the game picture is saved as a PNG in `%APPDATA%\Godot\app_userdata\HOOD\street_shots\screenshots`, named with the date and time (for example `shot_2026-12-15_14-03-22.png`). A second shot in the same second gets `_2`, `_3` and so on, so an older shot is never overwritten.

**Settings:** the screenshot key (F6 to F11 or Print Screen), **Hide the HUD in screenshots** (on by default), the image size (100% or 50%), a message after each shot, and **Open screenshots folder**.

**Good to know:**
- It only works on your own PC.
- With the HUD hidden, the game's on-screen UI disappears for about two frames while the picture is taken, then comes back exactly as it was, also if you turn the mod off mid-shot. Background layers and in-world screens stay in the picture; pop-up windows aren't hidden.
- The key doesn't replace any of the game's own bindings. If the game also uses the key you pick, both happen, so choose a free one.
- Holding the key takes one shot; there's a short pause before the next one.
- Print Screen may not reach the game on every system (Windows or another app can take it first). Pick an F key if it doesn't work.
- Shots are the size of the game's picture, not your monitor.

### Street Crosshair

Your own crosshair in the centre of the screen, drawn by the mod itself (no image files). Choose **Cross**, **Dot**, **Circle**, **Cross + Dot** or **T-shape**, and a colour: white, green, red, cyan, yellow, magenta, or any colour you pick.

**Settings:** turn it on or off, the style, the colour (with a custom colour picker), the size, thickness, gap and opacity, a dark outline that keeps it visible on bright walls, **Only on foot (hide while driving)** and **Hide when the mouse is free or a menu is open** (both on by default). The card has a live preview of your crosshair, and changes apply right away.

**Good to know:**
- It only changes your own screen. The game's own HUD is left as it is, and turning the mod off removes the crosshair completely.
- It always hides when there's no 3D camera (menus, loading screens). With the mouse option on, it also hides while the mouse pointer is showing or the game is paused.
- It works out whether you're driving from what the game tells it: your character being in a car, or the camera being inside a car. If it can't tell, it stays visible; turn off **Only on foot** if it ever hides on foot.

### Street Mix

A volume mixer. **MODS > Street Mix** has a slider for every sound channel (audio bus) the game has, from 0 to 150%, on top of the game's own volume settings, plus **Reset all to 100%**.

**Settings:** the sliders, and **Mute when the game window is in the background** (off by default).

**Good to know:**
- It only changes the sound on your own PC.
- The game's own volume settings keep working; the slider applies on top of whatever the game sets. The game's volumes come back exactly at 100% and when you turn the mod off.
- The background mute won't unmute sound the game muted itself.
- The card lists the channels that exist when you open it.

### Street Echo

The city's sound bounces off its walls. Four times a second the mod feels out the space around you and shapes a reverb and an echo on the game's sound to match. Gunshots and engines ring in an alley, boom down a tunnel, slap back off the far side of a square, and stay dry on an open road. Every change glides, so turning a corner sounds like turning a corner.

**Settings:** turn **Echo on** or off, set the **Strength**, pick the **Sounds** it works on (effects and ambience, or everything including music), and turn **Echoes off far walls** on or off. The card also shows what kind of place you're in right now (open ground, a street, an alley, or a tunnel or a room).

**Good to know:**
- It works out the space from 13 invisible rays cast from your view: around you, up and out, and straight up. They read the world and change nothing in it.
- The effects come off the game's sound when you turn it off.
- Only your own sound changes, so it works in co-op.

### Drip, Chrome and Neon Graffiti

All three replace the same community graffiti design with a hand-styled tag. It shows on the walls of the Curb Kings skate shop, the pawn shop and the laundromat, and in the random street graffiti pool.

![Drip Graffiti (left), Chrome Graffiti (middle) and Neon Graffiti (right) on a brick wall](docs/images/graffiti-preview.png)

*Left: Drip Graffiti (hot pink to yellow fill, cyan drips). Middle: Chrome Graffiti (silver fill, hot-magenta drips). Right: Neon Graffiti (electric blue to violet fill, acid-green drips).*

Turn on **only one** of the three, because they all replace the same image.

## Playing co-op

| Mod | Everyone needs it? | Notes |
| --- | --- | --- |
| Street Sweeper, Street Arsenal, Back Alley, Doorman | **Yes.** The lobby checks this. | Only the host gets the guns on spawn, so only the host's gift settings count. |
| Street Tune | **Yes.** The lobby checks this. | The preset isn't synced: everyone should pick the same preset and intensity as the host. |
| Street Nitro | **Yes.** The lobby checks this. | Each player boosts only the car they drive. |
| Street Hop | **Yes.** The lobby checks this. | Each player hops only the car they drive. |
| Street Flip | **Yes.** The lobby checks this. | Each player flips only the car they drive. |
| Street Cruise | **Yes.** The lobby checks this. | Each player cruises only the car they drive. |
| Street Ramps | **Yes.** The lobby checks this. | Each player's ramps are only in their own game: other players don't see them. |
| Street Gravity | **Yes.** The lobby checks this. | The gravity isn't synced: everyone should pick the same gravity as the host. |
| Bullet Time | **Yes.** The lobby checks this. | It doesn't work in co-op: it only slows time in single player. Turn it off before co-op if others don't have it. |
| Custom Liveries, Custom Graffiti, Street Grade, Street Glow, Street Rain, Street Trails, Street FOV, Title Storm, Grand Entrance, Street Scan, Street Rush, Street Aurora, Dash Speedo, Street Compass, Street Shots, Street Crosshair, the graffiti mods | No | They only change your own screen. |
| Sky Show | No | The fireworks are only in your own game: other players don't see them. |
| Street Storm | No | The lightning is only in your own game: other players don't see it. |
| Street Mix, Street Echo | No | They only change the sound on your own PC. |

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
