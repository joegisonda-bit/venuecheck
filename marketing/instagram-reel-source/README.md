# Hearth Instagram Reel: source

Everything needed to re-make `../hearth-instagram-reel.mp4` (30 s, 1080×1920, 30 fps).

- `ad.html`: the animation. `frame(t)` draws the video at time `t` seconds.
- `audio.py`: the original soundtrack, synthesized with numpy (no samples or licensed music).
- `data.json`: real Hearth data (neighborhood matches, typical rents, commute times), made by `data.js` from `index.html`.
- `map.json`: NYC borough outlines, simplified by `simplify_map.py` from the public dwillis/nyc-maps `boroughs.geojson`.
- `astoria-page.png`: screenshot of the real `/apartments/astoria/` page, made by `shots.js`.

To rebuild (needs Playwright's Chromium, Python with numpy, and ffmpeg):

    mkdir fr && node render.js
    python3 audio.py track.wav
    ffmpeg -i track.wav -af loudnorm=I=-14:TP=-1.5 track-norm.wav
    ffmpeg -framerate 30 -i fr/f%04d.jpg -i track-norm.wav -c:v libx264 -crf 17 -pix_fmt yuv420p -c:a aac -b:a 192k -shortest -movflags +faststart ../hearth-instagram-reel.mp4
    node cover.js

`render.js`, `cover.js` and `shots.js` write to fixed paths; adjust them if you move this folder.
The apartments in the video are labeled "Example listing": Hearth has no live listings yet.
