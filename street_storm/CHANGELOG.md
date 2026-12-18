# Street Storm changelog

## 1.0.0

- First release: branching lightning bolts made in code (random midpoint displacement, a main channel and three to six branches, drawn as camera-facing ribbons) from 320 m above you down to the first roof or street they meet, 60 to 1000 m away. Each strike flickers through two to four strokes that light the city with a DirectionalLight3D (with shadows, which can be turned off), an OmniLight3D where it struck and a screen flash under the HUD; at most three at once. The thunder is made in code (a crack and thump for strikes within 300 m, a long roll beyond) and waits as long as the strike was far (343 m/s, at most 4 s). A key strikes whatever you look at, or 200 m ahead; the default is the first of K, J, B, H, mouse 5 or 4 the game's own key map doesn't use. Settings: when (all the time, at night, with Street Rain's rain, only on the key), how often, key, thunder volume, shadows.
