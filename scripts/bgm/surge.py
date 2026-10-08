import re
import struct
from pathlib import Path

import numpy as np
from mido import Message
from pedalboard import load_plugin

from sampler import SR
from score import Note

PLUGIN = Path.home() / "Library/Audio/Plug-Ins/VST3/Surge XT.vst3"
PATCHES = Path.home() / "Library/Application Support/Surge XT"
FXP_HEADER = 60
JUCE_BASE64 = ".ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+"


def juce_encode(data: bytes) -> str:
    bits = int.from_bytes(data, "little")
    count = (len(data) * 8 + 5) // 6
    return f"{len(data)}." + "".join(JUCE_BASE64[(bits >> (6 * i)) & 63] for i in range(count))


# Surge reads its whole patch from the VST3 component state; the factory .fxp is the same blob behind a 60-byte FXP header,
# wrapped by JUCE as "VC2!" + length + XML whose <IComponent> holds JUCE's own little-endian base64.
def with_patch(state: bytes, fxp: Path) -> bytes:
    length = struct.unpack("<I", state[4:8])[0]
    xml = state[8:8 + length].decode()
    component = juce_encode(fxp.read_bytes()[FXP_HEADER:])
    xml = re.sub(r"<IComponent>.*?</IComponent>", lambda _: f"<IComponent>{component}</IComponent>", xml, flags=re.S).encode()
    return b"VC2!" + struct.pack("<I", len(xml)) + xml


class Surge:
    def __init__(self):
        assert PLUGIN.exists(), f"Surge XT VST3 not found at {PLUGIN}"
        self.plugin = load_plugin(str(PLUGIN))
        self.initial = self.plugin.raw_state

    # The patch is applied on the next audio block, so a silent warm-up block has to run before any note.
    def stem(self, patch: str, notes: list[Note], seconds_per_beat: float, loop_beats: float, passes: int, frames: int, transpose: int = 0) -> np.ndarray:
        self.plugin.raw_state = with_patch(self.initial, PATCHES / patch)
        self.plugin.reset()
        self.plugin([], duration=1.0, sample_rate=SR, reset=False)
        events = []
        for k in range(passes):
            for note in notes:
                start = (k * loop_beats + note.beat) * seconds_per_beat
                velocity = int(np.clip(round(note.velocity * 127), 1, 127))
                events.append((start, 1, Message("note_on", note=note.midi + transpose, velocity=velocity)))
                events.append((start + note.length * seconds_per_beat, 0, Message("note_off", note=note.midi + transpose)))
        events.sort(key=lambda event: event[:2])
        audio = self.plugin([message.copy(time=time) for time, _, message in events], duration=frames / SR, sample_rate=SR, reset=False)
        return audio.T[:frames].astype(np.float64)
