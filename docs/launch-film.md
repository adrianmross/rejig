# The launch film

[Back to the README](../README.md)


`reel/launch.hf` is the film: 44 seconds, 1920 x 1080 at 60 fps, a
[HyperFrames](https://github.com/heygen-com/hyperframes) page. The screens and
windows in it are drawn in HTML and follow Rejig's own keys and layouts; it is
an illustration, not a screen recording. Tiles glide in the film where the app
places them at once.

```sh
npx hyperframes render reel/launch.hf -f 60 -o rejig-launch.mp4
```

- `film.js`: every scene and its time, on a half-second beat
- `windows.js`, `film.css`: what is in the windows, and the look
- `sound.py`: the score and effects, all synthesised, on the same times:
  `python3 sound.py film.wav && ffmpeg -i film.wav -af volume=-1.5dB -b:a 256k assets/film.m4a`

## Screen recordings

`reel/build.sh` films clips of the real app with
[reel](https://github.com/adrianmross/reel) into `reel/clips/`, from the
storyboard in `reel/launch.json`. It films Rejig's own practice windows, tiled on
the agent screen (`rejig agent-screen tile`), so nothing of yours is in the picture.
