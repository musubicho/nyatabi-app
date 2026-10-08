# Recap video BGM

Renders the built-in background music for trip recap videos from code. Each piece is a score module (`window_seat.py`, `above_the_map.py`) played through sampled instruments and, for synth voices, Surge XT factory patches.

```sh
python3 scripts/bgm/fetch_samples.py build/bgm-samples
cd scripts/bgm
uv run render.py window_seat ../../build/bgm-samples ../../App/Resources/Music ../../build/bgm
uv run render.py above_the_map ../../build/bgm-samples ../../App/Resources/Music ../../build/bgm
```

## Sources

| Source | Used for | License |
|---|---|---|
| [jRhodes3d](https://github.com/sfzinstruments/jlearman.jRhodes3d) | Rhodes Mark I | Free for music made with it (CC0 for musicians); redistributing the samples themselves is CC BY-NC, so only rendered audio ships |
| [D. Smolken double bass](https://github.com/sfzinstruments/dsmolken.double-bass) | Pizzicato bass | CC0 |
| [Virtuosity Drums](https://github.com/sfzinstruments/virtuosity_drums) (mid mic) | Kick, snare, cross-stick, hi-hat | CC0 |
| [VCSL](https://github.com/sgossner/VCSL) | Vibraphone, claps, shaker | CC0 |
| [Surge XT](https://surge-synthesizer.github.io/) factory patches | Pad, arpeggio, lead and bass of Above the Map | GPL synth; its rendered audio is not covered by the GPL |

`fetch_samples.py` pulls only the folders the scores use, through sparse git checkouts (plain HTTP downloads from GitHub get truncated on large files).

Surge XT has to be installed as a VST3 at `~/Library/Audio/Plug-Ins/VST3/Surge XT.vst3`, with its data at `~/Library/Application Support/Surge XT`. `brew install --cask surge-xt` puts them under `/Library` and needs sudo; copying the `.vst3` and the resources payload out of the installer pkg into those user folders works without it. The renderer loads it through [pedalboard](https://github.com/spotify/pedalboard).

## Output

Each piece produces two ALAC files:

- `<name>.head.caf` — the first cycle, starting from silence. Play it once at the start of a video.
- `<name>.loop.caf` — one cycle that already carries the previous cycle's reverb and release tails. Repeat it after `head` as many times as needed.

Every voice is rendered as its own stem and matched to the `level` in its `Voice` (90th percentile of 50 ms RMS while it plays), then mixed, normalized to −16 LUFS and limited to −1 dBTP.

Sampled voices repeat sample-exactly, so `head + loop + loop + …` equals an uninterrupted performance. Surge patches carry free-running modulation that differs from pass to pass, and each render of them differs slightly; when the renderer finds the passes differ, it blends the last 250 ms of `loop` into the ending of `head`, so whatever precedes the loop's start is the same in both cases.

The renderer prints integrated loudness, true peak, the periodicity error between passes and the seam error. Listen to `build/bgm/<name>.preview.m4a` (head + loop + loop) before shipping a change.
