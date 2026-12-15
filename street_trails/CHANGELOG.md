# Street Trails changelog

## 1.0.0

- First release: glowing light trails behind cars, like long-exposure tail lights. Two camera-facing ribbons per car, drawn in code with an ImmediateMesh and an unshaded additive material, stream from the rear corners while the car moves faster than about 9 km/h and fade out over the trail length. Only the car you're driving or every car (at most 8 cars, the ones nearest the camera), colour presets (Red, Cyan, Magenta, Lime, Gold, Rainbow), a length slider from 0.5 to 6 seconds and a width slider from 4 to 40 cm. At most 960 trail points in all. Changes in the settings card apply right away, also to cars that show up later. The game's cars are never touched; every trail is removed when the trails are switched off or the mod is turned off.
