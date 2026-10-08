from dataclasses import dataclass


@dataclass
class Note:
    beat: float
    midi: int
    length: float
    velocity: float
    voice: str


@dataclass
class Voice:
    instrument: str
    bus: str
    level: float
    curve: float = 1.5
    pan: float = 0.0
    attack: float = 0.0
    release: float = 0.3
    patch: str | None = None
    transpose: int = 0
