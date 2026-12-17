# Street FOV changelog

## 1.0.1

- Records the mod's Steam Workshop item (3857512555) in mod.json as `workshop_id`, so publishing from the game updates that item instead of creating a new one.

## 1.0.0

- First release: your own field of view, one for on foot and one for driving (50 to 110 degrees), set on the game's active camera every frame so a reset by the game is undone at once. An optional speed kick widens the view with speed while driving, smoothed, with a strength slider. Turning it off, or the game switching cameras, puts the game's own field of view back exactly. The settings card has on/off, both sliders, the speed kick and its strength, and a Reset button; changes apply right away and are saved.
