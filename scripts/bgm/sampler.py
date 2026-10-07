import re
from functools import lru_cache
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import resample

SR = 44_100
PITCH_CLASS = {"C": 0, "C#": 1, "D": 2, "D#": 3, "E": 4, "F": 5, "F#": 6, "G": 7, "G#": 8, "A": 9, "A#": 10, "B": 11}


def load_wav(path: Path) -> np.ndarray:
    sr, data = wavfile.read(path)
    assert sr == SR, f"{path} is {sr} Hz"
    scale = {np.dtype("int16"): 32768.0, np.dtype("int32"): 2147483648.0}.get(data.dtype, 1.0)
    audio = data.astype(np.float64) / scale
    if audio.ndim == 1:
        audio = np.stack([audio, audio], axis=1)
    peak = np.abs(audio).max()
    onset = int(np.argmax(np.abs(audio).max(axis=1) > peak * 0.02))
    return audio[max(0, onset - int(0.004 * SR)):]


class Instrument:
    def __init__(self, folder: Path, pattern: str, layers: list[str], lowest: int, highest: int):
        self.zones: dict[str, dict[int, list[Path]]] = {layer: {} for layer in layers}
        for file in sorted(folder.glob("*.wav")):
            match = re.search(pattern, file.name)
            if not match or match.group("layer") not in self.zones:
                continue
            midi = 12 * (int(match.group("octave")) + 2) + PITCH_CLASS[match.group("note")]
            if lowest <= midi <= highest:
                self.zones[match.group("layer")].setdefault(midi, []).append(file)
        self.layers = layers

    def layer_for(self, velocity: float) -> str:
        index = min(int(velocity * len(self.layers)), len(self.layers) - 1)
        while not self.zones[self.layers[index]] and index > 0:
            index -= 1
        return self.layers[index]

    @lru_cache(maxsize=None)
    def render(self, midi: int, layer: str, variant: int) -> np.ndarray:
        zone = self.zones[layer]
        root = min(zone, key=lambda m: (abs(m - midi), m < midi))
        audio = load_wav(zone[root][variant % len(zone[root])])
        if root == midi:
            return audio
        ratio = 2 ** ((midi - root) / 12)
        return resample(audio, int(round(len(audio) / ratio)), axis=0)

    def note(self, midi: int, velocity: float, hold: float, release: float, attack: float = 0.0, variant: int = 0) -> np.ndarray:
        return shape(self.render(midi, self.layer_for(velocity), variant), hold, release, attack)


class Kit:
    def __init__(self, folder: Path, pattern: str):
        self.files = sorted(f for f in folder.glob("*.wav") if re.search(pattern, f.name))

    @lru_cache(maxsize=None)
    def render(self, variant: int) -> np.ndarray:
        return load_wav(self.files[variant % len(self.files)])

    def note(self, midi: int, velocity: float, hold: float, release: float, attack: float = 0.0, variant: int = 0) -> np.ndarray:
        return shape(self.render(variant), hold, release, attack)


def shape(source: np.ndarray, hold: float, release: float, attack: float) -> np.ndarray:
    hold_n = int(hold * SR)
    release_n = int(release * SR)
    length = min(len(source), hold_n + release_n)
    env = np.ones(length)
    if attack > 0:
        attack_n = min(int(attack * SR), length)
        env[:attack_n] = np.sin(np.linspace(0, np.pi / 2, attack_n)) ** 2
    if length > hold_n:
        tail = length - hold_n
        env[hold_n:] *= np.exp(-np.arange(tail) / (release_n / 5))
    return source[:length] * env[:, None]
