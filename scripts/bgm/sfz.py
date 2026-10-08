import re
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

import numpy as np

from sampler import read, repitch, shape

NOTE = {"c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11}
SCOPES = ("global", "master", "group")


def key_number(value: str) -> int:
    if value.lstrip("-").isdigit():
        return int(value)
    match = re.fullmatch(r"([a-gA-G])([#b]?)(-?\d)", value)
    pitch = NOTE[match.group(1).lower()] + {"#": 1, "b": -1, "": 0}[match.group(2)]
    return 12 * (int(match.group(3)) + 1) + pitch


@dataclass(frozen=True)
class Region:
    sample: Path
    lokey: int
    hikey: int
    center: int
    lovel: int
    hivel: int
    seq_position: int
    seq_length: int
    tune: float
    volume: float


def parse(path: Path, base: Path) -> list[Region]:
    text = re.sub(r"//.*", "", path.read_text(errors="ignore"))
    scopes: dict[str, dict[str, str]] = {name: {} for name in SCOPES}
    control: dict[str, str] = {}
    current: dict[str, str] = {}
    raw_regions: list[dict[str, str]] = []
    for header, key, value in re.findall(r"<(\w+)>|(\w+)=(.*?)(?=\s+\w+=|\s*<|\s*$)", text, re.M):
        if header == "region":
            current = scopes["global"] | scopes["master"] | scopes["group"]
            raw_regions.append(current)
        elif header in SCOPES:
            for name in SCOPES[SCOPES.index(header):]:
                scopes[name] = {}
            current = scopes[header]
        elif header == "control":
            current = control
        elif header:
            current = {}
        else:
            current[key] = value.strip()
    folder = base / control.get("default_path", "").replace("\\", "/")
    regions = []
    for op in raw_regions:
        if "sample" not in op:
            continue
        key = op.get("key")
        regions.append(Region(
            sample=(folder / op["sample"].replace("\\", "/")).resolve(),
            lokey=key_number(op.get("lokey", key or "0")),
            hikey=key_number(op.get("hikey", key or "127")),
            center=key_number(op.get("pitch_keycenter", key or "60")),
            lovel=int(op.get("lovel", 1)),
            hivel=int(op.get("hivel", 127)),
            seq_position=int(op.get("seq_position", 1)),
            seq_length=int(op.get("seq_length", 1)),
            tune=float(op.get("tune", 0)) / 100 + float(op.get("transpose", 0)),
            volume=float(op.get("volume", 0)),
        ))
    return [r for r in regions if r.sample.exists()]


class Sfz:
    def __init__(self, path: Path, base: Path | None = None, pitched: bool = True):
        self.regions = parse(path, base or path.parent)
        self.pitched = pitched
        assert self.regions, f"no playable regions in {path}"

    def pick(self, midi: int, velocity: float, variant: int) -> Region:
        vel = int(np.clip(round(velocity * 127), 1, 127))
        key = midi if self.pitched else self.regions[0].lokey
        matches = [r for r in self.regions if r.lokey <= key <= r.hikey and r.lovel <= vel <= r.hivel]
        if not matches:
            matches = [min(self.regions, key=lambda r: (abs(r.center - key), abs((r.lovel + r.hivel) / 2 - vel)))]
        position = variant % matches[0].seq_length + 1
        return next((r for r in matches if r.seq_position == position), matches[0])

    @lru_cache(maxsize=None)
    def render(self, midi: int, region: Region) -> np.ndarray:
        shift = (midi - region.center if self.pitched else 0) + region.tune
        return repitch(read(region.sample), shift) * 10 ** (region.volume / 20)

    def note(self, midi: int, velocity: float, hold: float, release: float, attack: float = 0.0, variant: int = 0) -> np.ndarray:
        return shape(self.render(midi, self.pick(midi, velocity, variant)), hold, release, attack)
