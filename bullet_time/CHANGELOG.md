# Bullet Time changelog

## 1.0.0

- First release: slow motion on a key in single player. Engine.time_scale eases to the chosen speed (10 to 60%, default 25%) over a quarter second and back over a third; the game's sound optionally slows with it (AudioServer playback speed). A screen effect of the mod's own under the HUD drains the colour, darkens the edges, splits the colours a little towards them and sends one ripple out on the way in; a whoosh in and out and a heartbeat loop, all made in code. A meter in the HUD gives 6 seconds from full and refills over 12 (timed on the real clock); it ends by itself when empty. Won't start with other players in the session and ends at once if someone joins; ends when the game pauses; only starts while playing (mouse captured). Normal speed and sound come back exactly when it ends and when the mod is turned off. Settings: key (Caps Lock, B, V, mouse side buttons), hold or toggle, slowed speed, slowed sound, screen effect.
