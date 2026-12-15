# Street Gravity changelog

## 1.0.0

- First release: gravity presets for the whole world (Normal, Light 0.6x, Moon 0.17x, Heavy 1.6x) and a Custom slider from 0.1x to 2.0x. Scales the gravity of every 3D physics world the game uses, the `physics/3d/default_gravity` project setting that character scripts read, and the gravity of areas that set their own. Worlds and areas that appear later get it too, and a gravity the game sets itself while the mod is on is followed, never multiplied twice. The game's original gravity comes back exactly on Normal and when the mod is turned off. Changes in the settings card apply right away, with no restart.
