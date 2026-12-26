# The launch film

[Back to the README](../README.md)


`reel/launch.hf` is the film: 46 seconds, 1920 x 1080 at 60 fps, a
[HyperFrames](https://github.com/heygen-com/hyperframes) page. The screens and
windows in it are drawn in HTML and follow Rejig's own keys and layouts; it is
an illustration, not a screen recording. Tiles glide in the film where the app
places them at once.

```sh
cd reel/launch.hf
node lens/plates.mjs index.html lens/agent.json /tmp/plates          # the agent scene's windows, as pictures
node lens/shoot.mjs lens/agent.js /tmp/plates assets/agent.mp4       # filmed: about 15 minutes, no graphics card needed
cd ../.. && npx hyperframes render reel/launch.hf -f 60 -o rejig-launch.mp4
```

The two `lens` commands need Playwright; `assets/agent.mp4` is not in git.

- `film.js`: every scene and its time, in two-second bars from 4.0
- `windows.js`, `film.css`: what is in the windows, and the look
- `keys.py`: when each typed key goes down and comes up; writes `typing.js`,
  which the picture follows, and the sound too for the two commands (the
  shortcuts' keys are timed in `sound.py`)
- `lens/`: the agent scene (26.5 to 41.4). `film.js` still plays it flat, and
  `plates.mjs` pictures its windows from that; `lens.js` hangs them in space as
  screens and films them with a camera that has a focus, close enough to see
  the display's pixels, and `agent.js` says where the camera is, shot by shot.
  After the way the [Rex launch film](https://x.com/almonk/status/2128782424326738428) was made
- `sound.py`: the effects and the recorded keys on the same times, over one of two
  scores: `score_plucks.py` (plucked strings and sung syllables) or
  `score_beat.py` (drums and keys, the first one), both played on `synth.py`.
  `python3 sound.py film.wav plucks && ffmpeg -i film.wav -af volume=-1.5dB,lowpass=18000 -b:a 256k assets/film.m4a`
- `switches/`: the Cherry MX Brown recordings, one press and one release for each
  key, from [Mechvibes](https://github.com/hainguyents13/mechvibes) (MIT)

## Screen recordings

`reel/build.sh` films clips of the real app with
[reel](https://github.com/adrianmross/reel) into `reel/clips/`, from the
storyboard in `reel/launch.json`. It films Rejig's own practice windows, tiled on
the agent screen (`rejig agent-screen tile`), so nothing of yours is in the picture.
