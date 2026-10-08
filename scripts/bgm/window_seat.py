from score import Note, Voice

NAME = "window-seat"
BPM = 100
BARS = 16
TIMING_SPREAD = 0.005
LOWPASS = 6500

VOICES = {
    "keys": Voice("rhodes", "keys", -14, curve=1.0, release=0.6),
    "vibes": Voice("vibes", "lead", -16, curve=1.3, pan=0.2, release=0.8),
    "bass": Voice("double_bass", "bass", -15, curve=1.0, release=0.12),
    "kick": Voice("kick", "drums", -15, curve=1.0),
    "snare": Voice("snare", "drums", -17, curve=1.0, pan=0.05),
    "cross_stick": Voice("cross_stick", "drums", -19, curve=1.0, pan=0.05, release=0.2),
    "hat": Voice("hat", "drums", -26, curve=1.2, pan=-0.2, release=0.08),
}

BUSES = {"keys": (1.0, 0.25), "lead": (0.9, 0.35), "bass": (1.0, 0.04), "drums": (1.0, 0.08)}

CHORDS = [
    ([59, 62, 66, 69], 31, 38),
    ([57, 61, 64, 68], 30, 37),
    ([55, 59, 62, 66], 28, 35),
    ([55, 61, 66, 71], 33, 40),
]

THEME = [
    [(0.5, 78, 0.5), (1, 76, 0.5), (1.5, 74, 1.5)],
    [(0.75, 73, 0.5), (1.5, 76, 1), (2.5, 69, 1.5)],
    [(0.5, 78, 0.5), (1, 79, 0.5), (1.5, 81, 1), (2.5, 78, 1)],
    [(0, 76, 1.5), (2, 73, 0.5), (2.5, 71, 1.5)],
]

VARIATION = [
    [(0.5, 81, 0.5), (1, 83, 0.5), (1.5, 81, 1), (2.75, 78, 1)],
    [(0.5, 76, 1), (1.5, 73, 0.5), (2, 76, 2)],
    [(0, 74, 0.5), (0.5, 76, 0.5), (1, 78, 1.5), (3, 81, 1)],
    [(0, 79, 2), (2, 76, 0.5), (2.5, 73, 1.5)],
]


def score() -> list[Note]:
    notes: list[Note] = []
    for bar in range(BARS):
        chord, root, fifth = CHORDS[bar % 4]
        base = bar * 4
        for start, length, velocity in ((0, 2.5, 0.5), (2.5, 1.5, 0.4)):
            for i, midi in enumerate(chord):
                notes.append(Note(base + start + i * 0.01, midi, length, velocity, "keys"))
        if bar >= 2:
            for start, midi, length in ((0, root, 1.5), (1.5, root, 0.5), (2.5, fifth, 1), (3.5, root + 12, 0.5)):
                notes.append(Note(base + start, midi, length, 0.75 if start == 0 else 0.6, "bass"))
            for start, velocity in ((0, 0.85), (1.75, 0.45), (2.5, 0.7)):
                notes.append(Note(base + start, 0, 0.5, velocity, "kick"))
            backbeat = "cross_stick" if bar < 8 else "snare"
            for start in (1, 3):
                notes.append(Note(base + start, 0, 0.5, 0.7, backbeat))
            for step in range(8):
                notes.append(Note(base + step * 0.5, 0, 0.25, 0.55 if step % 2 == 0 else 0.35, "hat"))
            if bar % 4 == 3:
                notes.append(Note(base + 3.75, 0, 0.25, 0.3, "hat"))
        if bar >= 4:
            melody = VARIATION if 8 <= bar < 12 else THEME
            for start, midi, length in melody[bar % 4]:
                notes.append(Note(base + start, midi, length, 0.6, "vibes"))
    return notes
