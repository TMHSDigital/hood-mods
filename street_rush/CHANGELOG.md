# Street Rush changelog

## 1.0.0

- First release: a speed effect that grows from a chosen starting speed (40 to 120 km/h, default 70) to full 110 km/h above it. The speed is the game camera's own, measured every frame (a jump of over 60 metres in a frame, like a respawn, is ignored). A screen shader of the mod's own under the HUD adds a zoom blur toward the middle, a slight colour split, white speed lines and darker corners; the camera's h_offset and v_offset tremble a few centimetres and are put back exactly afterwards (keeping any change the game makes meanwhile); a looping wind roar made in code rises in volume and pitch. Settings: on or off, screen effect, speed lines, camera tremble, wind sound, starting speed, strength.
