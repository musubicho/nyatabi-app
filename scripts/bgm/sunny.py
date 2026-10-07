from score import Note, Voice

NAME = "sunny"
BPM = 118
BARS = 24
TIMING_SPREAD = 0.004

VOICES = {
    "melody": Voice("piano", "piano", 1.0, curve=1.5, release=0.18),
    "bass": Voice("piano", "piano", 0.68, curve=1.5, release=0.12),
    "chords": Voice("piano", "piano", 0.52, curve=1.5, release=0.08),
    "glock": Voice("glock", "bells", 1.1, curve=1.2, pan=0.25, release=0.6),
    "pizz": Voice("pizz_violin", "strings", 0.66, curve=1.3, pan=-0.35, release=0.25),
    "pizz_bass": Voice("pizz_cello", "strings", 0.42, curve=1.3, pan=0.2, release=0.25),
    "shaker": Voice("shaker", "percussion", 0.62, curve=1.0, pan=0.3, release=0.05),
    "kick": Voice("kick", "percussion", 0.22, curve=1.0, release=0.1),
}

BUSES = {"piano": (1.0, 0.14), "bells": (1.0, 0.30), "strings": (0.9, 0.22), "percussion": (1.0, 0.06)}

G = (43, 38, [59, 62, 67])
D_FS = (42, 45, [57, 62, 66])
EM = (40, 47, [59, 64, 67])
C = (36, 43, [60, 64, 67])
G_B = (47, 38, [59, 62, 67])
AM7 = (45, 40, [60, 64, 67])
D7 = (38, 45, [57, 60, 66])
D = (38, 45, [57, 62, 66])
BM7 = (47, 42, [57, 62, 66])
D7SUS = (38, 45, [57, 60, 67])

VERSE_HARMONY = [[G], [D_FS], [EM], [C], [G_B], [C], [AM7], [D7]]
BRIDGE_HARMONY = [[C], [D], [BM7], [EM], [C], [D], [G_B, C], [AM7, D7]]
HARMONY = VERSE_HARMONY + BRIDGE_HARMONY + VERSE_HARMONY[:7] + [[D7SUS, D7]]

VERSE = [
    [(0, 74, 0.5), (0.5, 79, 0.5), (1, 79, 0.5), (1.5, 81, 0.5), (2, 83, 1), (3, 79, 1)],
    [(0, 81, 1.5), (1.5, 78, 0.5), (2, 74, 1.5)],
    [(0, 71, 0.5), (0.5, 76, 0.5), (1, 76, 0.5), (1.5, 78, 0.5), (2, 79, 1), (3, 76, 1)],
    [(0, 79, 1.5), (1.5, 76, 0.5), (2, 72, 1.5), (3.5, 74, 0.5)],
    [(0, 74, 0.5), (0.5, 79, 0.5), (1, 79, 0.5), (1.5, 81, 0.5), (2, 83, 1), (3, 86, 1)],
    [(0, 84, 1), (1, 83, 0.5), (1.5, 81, 0.5), (2, 79, 1), (3, 76, 1)],
    [(0, 81, 0.5), (0.5, 79, 0.5), (1, 76, 0.5), (1.5, 79, 0.5), (2, 81, 1), (3, 79, 1)],
    [(0, 78, 1.5), (1.5, 76, 0.5), (2, 74, 1), (3, 72, 0.5), (3.5, 74, 0.5)],
]

BRIDGE = [
    [(0, 76, 0.5), (0.5, 79, 1), (1.5, 76, 0.5), (2, 84, 1.5), (3.5, 83, 0.5)],
    [(0, 81, 0.5), (0.5, 78, 1), (1.5, 74, 0.5), (2, 81, 1.5), (3.5, 79, 0.5)],
    [(0, 78, 0.5), (0.5, 74, 1), (1.5, 71, 0.5), (2, 78, 1), (3, 81, 1)],
    [(0, 79, 2), (2, 78, 0.5), (2.5, 76, 0.5), (3, 74, 1)],
    [(0, 76, 0.5), (0.5, 79, 1), (1.5, 76, 0.5), (2, 84, 1), (3, 88, 1)],
    [(0, 86, 1.5), (1.5, 84, 0.5), (2, 81, 1), (3, 78, 1)],
    [(0, 79, 1), (1, 83, 1), (2, 88, 1), (3, 84, 1)],
    [(0, 83, 1), (1, 81, 0.5), (1.5, 79, 0.5), (2, 78, 1), (3, 76, 0.5), (3.5, 78, 0.5)],
]

FINAL_BAR = [(0, 81, 1.5), (1.5, 79, 0.5), (2, 78, 1.5)]

MELODY = VERSE + BRIDGE + VERSE[:7] + [FINAL_BAR]


def piano(notes: list[Note], bar: int) -> None:
    lift = 0.0 if bar < 8 else 0.05
    for beat, midi, length in MELODY[bar]:
        accent = 0.06 if beat in (0, 2) else 0.0
        syncopated = 0.04 if beat % 1 == 0.5 and length >= 1 else 0.0
        notes.append(Note(bar * 4 + beat, midi, length * 0.92, 0.6 + lift + accent + syncopated, "melody"))
    segments = HARMONY[bar]
    span = 4 / len(segments)
    for index, (root, fifth, chord) in enumerate(segments):
        start = bar * 4 + index * span
        if span == 4:
            notes.append(Note(start, root, 0.9, 0.55, "bass"))
            notes.append(Note(start + 2, fifth, 0.9, 0.5, "bass"))
            stabs = [(1, 0.5), (3, 0.5), (3.5, 0.42)]
        else:
            notes.append(Note(start, root, 0.9, 0.55, "bass"))
            stabs = [(1, 0.5)]
        for offset, velocity in stabs:
            for midi in chord:
                notes.append(Note(start + offset, midi, 0.35, velocity, "chords"))


def strings(notes: list[Note], bar: int) -> None:
    segments = HARMONY[bar]
    span = 4 / len(segments)
    for index, (root, fifth, chord) in enumerate(segments):
        start = bar * 4 + index * span
        notes.append(Note(start, root + 12 if root < 40 else root, 0.5, 0.6, "pizz_bass"))
        if span == 4:
            notes.append(Note(start + 2, fifth + 12 if fifth < 40 else fifth, 0.5, 0.5, "pizz_bass"))
        for offset in ([0.5, 1.5, 2.5, 3.5] if span == 4 else [0.5, 1.5]):
            for midi in chord[1:]:
                notes.append(Note(start + offset, midi, 0.25, 0.45, "pizz"))


def rhythm(notes: list[Note], bar: int) -> None:
    for step in range(8):
        velocity = 0.75 if step % 2 else 0.45
        notes.append(Note(bar * 4 + step * 0.5, 0, 0.3, velocity, "shaker"))
    if bar < 8:
        return
    kicks = [0, 2] if bar != BARS - 1 else [0, 2, 3, 3.5]
    for beat in kicks:
        notes.append(Note(bar * 4 + beat, 0, 0.6, 0.8, "kick"))


def score() -> list[Note]:
    notes: list[Note] = []
    for bar in range(BARS):
        piano(notes, bar)
        rhythm(notes, bar)
        if bar >= 8:
            strings(notes, bar)
        if bar >= 16:
            for beat, midi, length in MELODY[bar]:
                notes.append(Note(bar * 4 + beat, midi + 12, length, 0.55, "glock"))
    return notes
