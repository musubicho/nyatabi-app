from score import Note, Voice

NAME = "postcard"
BPM = 76
BARS = 16

VOICES = {
    "melody": Voice("piano", "piano", 1.0, curve=1.6, release=0.35, pedal=True),
    "accompaniment": Voice("piano", "piano", 0.62, curve=1.6, release=0.35, pedal=True),
    "violin": Voice("violin", "strings", 0.30, curve=1.4, pan=-0.3, attack=0.45, release=0.9),
    "cello": Voice("cello", "strings", 0.42, curve=1.4, pan=0.3, attack=0.45, release=0.9),
}

BUSES = {"piano": (1.0, 0.22), "strings": (0.75, 0.38)}


MELODY = [
    [(0, 72, 1.5), (1.5, 69, 0.5), (2, 72, 1), (3, 77, 1)],
    [(0, 76, 1.5), (1.5, 74, 0.5), (2, 72, 2)],
    [(0, 69, 1.5), (1.5, 72, 0.5), (2, 74, 1), (3, 77, 1)],
    [(0, 74, 1.5), (1.5, 72, 0.5), (2, 69, 2)],
    [(0, 72, 1.5), (1.5, 69, 0.5), (2, 72, 1), (3, 77, 1)],
    [(0, 79, 1), (1, 77, 1), (2, 74, 2)],
    [(0, 70, 1), (1, 74, 1), (2, 77, 1), (3, 76, 1)],
    [(0, 76, 1.5), (1.5, 74, 0.5), (2, 72, 2)],
    [(0, 74, 1), (1, 77, 1), (2, 82, 1.5), (3.5, 81, 0.5)],
    [(0, 79, 1.5), (1.5, 76, 0.5), (2, 72, 1), (3, 76, 1)],
    [(0, 81, 1.5), (1.5, 79, 0.5), (2, 76, 1), (3, 72, 1)],
    [(0, 77, 2), (2, 76, 0.5), (2.5, 74, 0.5), (3, 72, 1)],
    [(0, 74, 1), (1, 77, 1), (2, 82, 1), (3, 86, 1)],
    [(0, 84, 1.5), (1.5, 81, 0.5), (2, 77, 2)],
    [(0, 82, 1), (1, 81, 1), (2, 79, 1), (3, 77, 1)],
    [(0, 79, 1.5), (1.5, 77, 0.5), (2, 76, 2)],
]

F = [41, 48, 53, 57]
C_E = [40, 43, 48, 52]
DM7 = [38, 45, 48, 53]
BBMAJ7 = [34, 41, 45, 50]
F_A = [45, 48, 53, 57]
BB = [34, 41, 46, 50]
GM7 = [43, 50, 53, 58]
CSUS = [36, 43, 48, 53]
C = [36, 43, 48, 52]
C7 = [36, 43, 46, 52]
AM7 = [33, 40, 43, 48]

HARMONY = [
    [(0, 4, F)], [(0, 4, C_E)], [(0, 4, DM7)], [(0, 4, BBMAJ7)],
    [(0, 4, F_A)], [(0, 4, BB)], [(0, 4, GM7)], [(0, 2, CSUS), (2, 2, C)],
    [(0, 4, BB)], [(0, 4, C)], [(0, 4, AM7)], [(0, 4, DM7)],
    [(0, 4, BB)], [(0, 4, F_A)], [(0, 4, GM7)], [(0, 2, CSUS), (2, 2, C7)],
]

ARPEGGIO = [0, 1, 2, 3, 2, 1, 2, 1]

VIOLINS = [
    [(0, 4, 65, 62)], [(0, 4, 67, 64)], [(0, 4, 67, 64)], [(0, 4, 65, 57)],
    [(0, 4, 65, 62)], [(0, 4, 65, 60)], [(0, 4, 65, 62)], [(0, 2, 65, 60), (2, 2, 64, 58)],
]

CELLO = [
    [(0, 53, 2), (2, 50, 2)],
    [(0, 52, 2), (2, 48, 2)],
    [(0, 52, 1), (1, 55, 1), (2, 57, 2)],
    [(0, 53, 2), (2, 57, 1), (3, 60, 1)],
    [(0, 62, 2), (2, 58, 2)],
    [(0, 57, 2), (2, 60, 2)],
    [(0, 58, 2), (2, 55, 2)],
    [(0, 53, 2), (2, 52, 2)],
]

STRING_SWELL = [0.55, 0.65, 0.75, 0.85, 0.9, 0.8, 0.6, 0.4]


def pedal_changes() -> list[float]:
    return [bar * 4 + start for bar, segments in enumerate(HARMONY) for start, _, _ in segments] + [BARS * 4]


def score() -> list[Note]:
    notes: list[Note] = []
    for bar, phrase in enumerate(MELODY):
        lift = 0.62 if bar < 8 else 0.74
        for beat, midi, length in phrase:
            accent = 0.06 if beat == 0 else 0.0
            notes.append(Note(bar * 4 + beat, midi, length, lift + accent, "melody"))
    for bar, segments in enumerate(HARMONY):
        for start, length, chord in segments:
            for step in range(int(length * 2)):
                beat = start + step * 0.5
                index = ARPEGGIO[int(beat * 2) % len(ARPEGGIO)]
                velocity = (0.42 if bar < 8 else 0.48) + (0.08 if step == 0 else 0.0)
                notes.append(Note(bar * 4 + beat, chord[index], 0.5, velocity, "accompaniment"))
    for offset, (violins, cello, swell) in enumerate(zip(VIOLINS, CELLO, STRING_SWELL)):
        bar = 8 + offset
        for start, length, upper, lower in violins:
            notes.append(Note(bar * 4 + start, upper, length, swell, "violin"))
            notes.append(Note(bar * 4 + start, lower, length, swell * 0.9, "violin"))
        for start, midi, length in cello:
            notes.append(Note(bar * 4 + start, midi, length, swell, "cello"))
    return notes
