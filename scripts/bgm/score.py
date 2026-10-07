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
    gain: float
    curve: float = 1.5
    pan: float = 0.0
    attack: float = 0.0
    release: float = 0.3
    pedal: bool = False
