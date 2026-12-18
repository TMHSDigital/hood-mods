# Street Echo changelog

## 1.0.0

- First release: a reverb and an echo (AudioEffectReverb and AudioEffectDelay) at the end of the game's "Sfx" and "Ambience" buses, or Master for everything, shaped four times a second from 13 rays cast from the camera (eight around, four up and out, one up; the bodies the camera rides on are skipped). Closed-in places get more reverb, bigger spaces a bigger room and a longer pre-delay, and walls that are far and few give a distinct echo timed by their distance (343 m/s). Changes glide; the effects go back on if the game rebuilds its buses and come off when the mod is turned off or leaves. Settings: on, strength (10 to 100%), sounds (effects or everything), distant echoes, and a readout of the kind of place you're in.
