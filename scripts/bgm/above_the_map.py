from score import Note, Voice

NAME = "above-the-map"
BPM = 100
BARS = 16

VOICES = {
    "pad": Voice("surge", "synths", -18, patch="patches_factory/Pads/Verb Pad.fxp"),
    "arp": Voice("surge", "synths", -19, patch="patches_factory/Plucks/Fantasy Bell.fxp"),
    "lead": Voice("surge", "synths", -16, patch="patches_factory/Plucks/Nice Pluck 2.fxp"),
    "bass": Voice("surge", "synths", -16, patch="patches_factory/Basses/Fingered.fxp", transpose=12),
    "kick": Voice("kick", "drums", -15, curve=1.0),
    "clap": Voice("clap", "drums", -18, curve=1.0),
    "hat": Voice("hat", "drums", -26, curve=1.3, pan=0.25, release=0.06),
    "shaker": Voice("shaker", "drums", -28, curve=1.4, pan=-0.3),
}

BUSES = {"synths": (1.0, 0.0), "drums": (1.0, 0.12)}

CHORDS = [
    ([50, 57, 62, 64, 66], [62, 66, 69, 74, 76], 38),
    ([49, 57, 59, 64], [61, 64, 69, 71, 73], 37),
    ([47, 54, 62, 64, 69], [59, 62, 66, 69, 71], 35),
    ([43, 57, 59, 62, 66], [59, 62, 66, 67, 71], 31),
]

ARPEGGIO = [0, 2, 1, 3, 2, 4, 3, 1, 0, 2, 4, 3, 1, 3, 2, 4]

LEAD = [
    [(0, 74, 1.5), (1.5, 76, 0.5), (2, 78, 2)],
    [(0, 76, 1.5), (1.5, 73, 0.5), (2, 69, 2)],
    [(0, 74, 1), (1, 78, 1), (2, 81, 1.5), (3.5, 79, 0.5)],
    [(0, 78, 3), (3, 76, 1)],
]


def score() -> list[Note]:
    notes: list[Note] = []
    for bar in range(BARS):
        pad, arpeggio, root = CHORDS[bar % 4]
        base = bar * 4
        for midi in pad:
            notes.append(Note(base, midi, 3.95, 0.6, "pad"))
        level = 0.5 if bar < 4 else 0.65
        for step in range(16):
            notes.append(Note(base + step * 0.25, arpeggio[ARPEGGIO[step]], 0.2, level + (0.1 if step % 4 == 0 else 0), "arp"))
        if bar >= 4:
            for step in range(8):
                notes.append(Note(base + step * 0.5, root, 0.4, 0.8 if step % 2 == 0 else 0.6, "bass"))
            for beat in range(4):
                notes.append(Note(base + beat, 0, 0.5, 0.8, "kick"))
        if bar >= 8:
            for beat in (1, 3):
                notes.append(Note(base + beat, 0, 0.5, 0.8, "clap"))
            for beat in range(4):
                notes.append(Note(base + beat + 0.5, 0, 0.1, 0.6, "hat"))
            for start, midi, length in LEAD[bar % 4]:
                notes.append(Note(base + start, midi, length, 0.7, "lead"))
        if bar >= 12:
            for step in range(16):
                notes.append(Note(base + step * 0.25, 0, 0.2, 0.7 if step % 2 else 0.45, "shaker"))
    return notes
