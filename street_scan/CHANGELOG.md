# Street Scan changelog

## 1.0.0

- First release: a key sends a sonar pulse across the city from where you stand. The pulse is a shader of the mod's own on a screen-filling quad under the game's camera: it rebuilds each pixel's place in the world from the depth buffer and lights a ring 140 metres a second outward, an echo ring 0.35 seconds behind, and a 4-metre grid along every surface in its wake, fading out at the chosen range. A sonar ping with three echoes, made in code, plays with it. The default key is the first of X, Z, G, N, mouse 4 or 5 the game's own key map doesn't use. Settings: key, colour (Cyan, Magenta, Amber, Green), range (150, 300, 600 m), grid lines, sound.
