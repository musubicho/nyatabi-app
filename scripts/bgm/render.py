# /// script
# dependencies = ["numpy", "scipy", "pyloudnorm", "soundfile", "pedalboard", "mido"]
# ///
import importlib
import subprocess
import sys
from pathlib import Path

import numpy as np
import pyloudnorm
from scipy.io import wavfile
from scipy.ndimage import minimum_filter1d
from scipy.signal import lfilter, butter, fftconvolve, resample_poly, sosfilt

from sampler import SR, Instrument, Kit
from sfz import Sfz
from surge import Surge

PASSES = 4
TARGET_LUFS = -16.0
TRUE_PEAK_CEILING = -1.0
SEAM = 0.25


def instruments(root: Path) -> dict[str, Instrument | Kit | Sfz]:
    struck = root / "VCSL/Idiophones/Struck Idiophones"
    drums = root / "sfz/virtuosity_drums/Programs"
    return {
        "rhodes": Sfz(root / "sfz/jlearman.jRhodes3d/jRhodes3d-mono-no-xfade.sfz"),
        "double_bass": Sfz(root / "sfz/dsmolken.double-bass/d_smolken_rubner_bass_pizz.sfz"),
        "vibes": Instrument(
            struck / "Vibraphone/Soft Mallets",
            r"Vibes_soft_(?P<note>[A-G]#?)(?P<octave>-?\d)_(?P<layer>v\d)_rr", ["v1", "v2"],
        ),
        "kick": Sfz(drums / "mappings/mid/kick_snoff_map.sfz", drums, pitched=False),
        "snare": Sfz(drums / "mappings/mid/snare_center_map.sfz", drums, pitched=False),
        "cross_stick": Sfz(drums / "mappings/mid/snare_crossstick_map.sfz", drums, pitched=False),
        "hat": Sfz(drums / "mappings/mid/hh_closed_map.sfz", drums, pitched=False),
        "clap": Kit(struck / "Claps", r"^Clap_rr"),
        "shaker": Kit(struck / "Shaker, Small", r"ShakerDouble"),
    }


def impulse_response(seconds: float = 3.2, seed: int = 7) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = int(seconds * SR)
    t = np.arange(n) / SR
    bands = [(butter(2, 400, "low", fs=SR, output="sos"), 2.6),
             (butter(2, [400, 3500], "band", fs=SR, output="sos"), 2.1),
             (butter(2, 3500, "high", fs=SR, output="sos"), 1.1)]
    ir = np.zeros((n, 2))
    for channel in range(2):
        noise = rng.standard_normal(n)
        for sos, rt60 in bands:
            ir[:, channel] += sosfilt(sos, noise) * np.exp(-6.9 * t / rt60)
    ir *= np.minimum(t / 0.04, 1)[:, None]
    predelay = np.zeros((int(0.022 * SR), 2))
    ir = np.vstack([predelay, ir])
    return ir / np.sqrt(np.sum(ir ** 2) / 2)


def place(bus: np.ndarray, audio: np.ndarray, start: int, gain: float, pan: float = 0.0) -> None:
    if start >= len(bus):
        return
    end = min(len(bus), start + len(audio))
    left, right = np.sqrt(0.5 * (1 - pan)), np.sqrt(0.5 * (1 + pan))
    bus[start:end, 0] += audio[: end - start, 0] * gain * left * 2 ** 0.5
    bus[start:end, 1] += audio[: end - start, 1] * gain * right * 2 ** 0.5


def playing_level(audio: np.ndarray) -> float:
    window = int(0.05 * SR)
    frames = audio[: len(audio) // window * window].reshape(-1, window, 2)
    rms = np.sqrt(np.mean(frames ** 2, axis=(1, 2)))
    active = rms[rms > rms.max() * 10 ** (-30 / 20)]
    return 20 * np.log10(max(np.percentile(active, 90), 1e-9))


def stems(piece, kit: dict, total: int, loop: int) -> dict[str, np.ndarray]:
    seconds_per_beat = 60 / piece.BPM
    spread = getattr(piece, "TIMING_SPREAD", 0.006)
    notes = piece.score()
    result = {}
    synth = None
    for name, voice in piece.VOICES.items():
        mine = [(index, note) for index, note in enumerate(notes) if note.voice == name]
        if voice.patch:
            synth = synth or Surge()
            result[name] = synth.stem(voice.patch, [note for _, note in mine], seconds_per_beat, piece.BARS * 4, PASSES, total, voice.transpose)
            continue
        stem = np.zeros((total, 2))
        for index, note in mine:
            jitter = np.random.default_rng(index)
            drift = float(np.clip(jitter.normal(0, spread), -0.004, 0.012))
            velocity = float(np.clip(note.velocity + jitter.normal(0, 0.025), 0.05, 1))
            audio = kit[voice.instrument].note(note.midi + voice.transpose, velocity, note.length * seconds_per_beat, voice.release, voice.attack, variant=index)
            for k in range(PASSES):
                start = k * loop + int(round((note.beat * seconds_per_beat + drift) * SR))
                place(stem, audio, max(start, 0), velocity ** voice.curve, voice.pan)
        result[name] = stem
    return result


def render(piece, kit: dict) -> tuple[np.ndarray, int]:
    loop = int(round(piece.BARS * 4 * 60 / piece.BPM * SR))
    total = loop * PASSES
    buses = {name: np.zeros((total, 2)) for name in piece.BUSES}
    for name, stem in stems(piece, kit, total, loop).items():
        voice = piece.VOICES[name]
        level = playing_level(stem[loop:2 * loop])
        print(f"  {name:12s} {level:6.1f} dB -> {voice.level:6.1f} dB")
        buses[voice.bus] += stem * 10 ** ((voice.level - level) / 20)

    ir = impulse_response()
    mix = np.zeros((total, 2))
    for name, bus in buses.items():
        dry, wet = piece.BUSES[name]
        mix += dry * bus + wet * fftconvolve(bus, ir, axes=0)[:total]
    mix = sosfilt(butter(1, 9000, "low", fs=SR, output="sos"), mix, axis=0)
    if hasattr(piece, "LOWPASS"):
        mix = sosfilt(butter(2, piece.LOWPASS, "low", fs=SR, output="sos"), mix, axis=0)
    return mix, loop


def limit(audio: np.ndarray, ceiling: float, lookahead: float = 0.004, release: float = 0.12) -> tuple[np.ndarray, np.ndarray]:
    level = np.abs(resample_poly(audio, 4, 1, axis=0)).max(axis=1).reshape(-1, 4).max(axis=1)
    want = np.minimum(1.0, ceiling / np.maximum(level, 1e-9))
    window = int(lookahead * SR)
    want = minimum_filter1d(want, 2 * window + 1)
    coeff = np.exp(-1 / (release * SR))
    gain, _ = lfilter([1 - coeff], [1, -coeff], want, zi=[coeff * want[0]])
    gain = np.minimum(gain, want)
    return audio * gain[:, None], gain


def true_peak_db(audio: np.ndarray) -> float:
    return 20 * np.log10(np.abs(resample_poly(audio, 4, 1, axis=0)).max())


def write_wav(path: Path, audio: np.ndarray) -> None:
    wavfile.write(path, SR, (np.clip(audio, -1, 1) * 32767).round().astype(np.int16))


def main() -> None:
    piece = importlib.import_module(sys.argv[1])
    samples, out, preview = Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4])
    out.mkdir(parents=True, exist_ok=True)
    mix, loop = render(piece, instruments(samples))
    mismatch = np.abs(mix[2 * loop:3 * loop] - mix[loop:2 * loop]).max() / np.abs(mix[loop:2 * loop]).max()
    print(f"periodicity error {20 * np.log10(max(mismatch, 1e-12)):.1f} dB (pass 3 vs pass 2)")
    # Synth modulation (free LFOs, random sources) does not repeat per pass, so the loop's ending is blended into the
    # head's ending: what follows either one is then the same natural continuation, the loop's own start.
    if mismatch > 10 ** (-60 / 20):
        n = int(SEAM * SR)
        blend = np.sin(np.linspace(0, np.pi / 2, n))[:, None] ** 2
        mix[2 * loop - n:2 * loop] = mix[2 * loop - n:2 * loop] * (1 - blend) + mix[loop - n:loop] * blend
        print(f"blended the last {SEAM * 1000:.0f} ms of the loop into the head's ending")
    meter = pyloudnorm.Meter(SR)
    ceiling = 10 ** ((TRUE_PEAK_CEILING - 0.3) / 20)
    gain = 1.0
    for _ in range(6):
        limited, _ = limit(mix * gain, ceiling)
        gain *= 10 ** ((TARGET_LUFS - meter.integrated_loudness(limited[loop:2 * loop])) / 20)
    mix, reduction = limit(mix * gain, ceiling)
    head, body = mix[:loop], mix[loop:2 * loop]
    seam = np.abs(body[-1] - head[-1]).max() / np.abs(body).max()
    print(f"loop {loop} samples = {loop / SR:.3f}s")
    print(f"loudness {meter.integrated_loudness(body):.1f} LUFS, true peak {max(true_peak_db(head), true_peak_db(body)):.1f} dBTP")
    print(f"seam error {20 * np.log10(max(seam, 1e-12)):.1f} dB (loop end vs head end)")
    body_reduction = -20 * np.log10(reduction[loop:2 * loop])
    print(f"limiter max {body_reduction.max():.1f} dB, active {np.mean(body_reduction > 0.5) * 100:.1f}% of the loop")

    preview.mkdir(parents=True, exist_ok=True)
    for part, audio in (("head", head), ("loop", body)):
        wav = preview / f"{piece.NAME}.{part}.wav"
        caf = out / f"{piece.NAME}.{part}.caf"
        decoded = preview / f"{piece.NAME}.{part}.decoded.wav"
        write_wav(wav, audio)
        subprocess.run(["afconvert", "-f", "caff", "-d", "alac", wav, caf], check=True)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16", caf, decoded], check=True)
        _, original = wavfile.read(wav)
        _, roundtrip = wavfile.read(decoded)
        assert np.array_equal(original, roundtrip), f"{caf} does not decode to the rendered samples"
    write_wav(preview / f"{piece.NAME}.preview.wav", np.vstack([head, body, body]))
    subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "256000", preview / f"{piece.NAME}.preview.wav", preview / f"{piece.NAME}.preview.m4a"], check=True)
    print(f"wrote {out / piece.NAME}.{{head,loop}}.caf, preview {preview / piece.NAME}.preview.m4a")

if __name__ == "__main__":
    main()
