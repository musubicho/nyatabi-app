# Recap video BGM

Renders the built-in background music for trip recap videos from code: each piece is a score module (`postcard.py`, `sunny.py`) played through CC0 samples from [VCSL](https://github.com/sgossner/VCSL) and [VSCO 2 CE](https://github.com/sgossner/VSCO-2-CE).

```sh
python3 scripts/bgm/fetch_samples.py build/bgm-samples
cd scripts/bgm
uv run render.py postcard ../../build/bgm-samples ../../App/Resources/Music ../../build/bgm
uv run render.py sunny ../../build/bgm-samples ../../App/Resources/Music ../../build/bgm
```

Each piece produces two ALAC files:

- `<name>.head.caf` — the first cycle, starting from silence. Play it once at the start of a video.
- `<name>.loop.caf` — one cycle that already carries the previous cycle's reverb and release tails. Repeat it after `head` as many times as needed; `head + loop + loop + …` is sample-identical to an uninterrupted performance.

The renderer prints the periodicity error (pass 3 vs pass 2 of a four-pass render; anything below −200 dB means the loop point is exact), integrated loudness (targets −16 LUFS) and true peak (ceiling −1 dBTP). Listen to `build/bgm/<name>.preview.m4a` (head + loop + loop) before shipping a change.
