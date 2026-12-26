---
id: T-042
title: A 7th-fret harmonic shows its note
status: todo
milestone: M3
owner: unassigned
created: 2026-12-26
---

## Goal

Many guitarists tune by the harmonics at the 5th, 7th and 12th frets. The owner played one at the 7th on the Redmi and no note came. It should show its
own note, as any string does, or the screen should say why it cannot.

## Context

Read: `docs/AUDIO_ENGINE.md` §2 (the gate) and §3 (two strings ringing), `docs/adr/0031`, `docs/adr/0033`, `docs/adr/0046`, `adr/0037` for recordings. It is `dsp` work, so its
plan needs the owner's approval first.

A 7th-fret harmonic is the string's third partial: B3 on the low E, an octave and a fifth up. **What synthetic harmonics show** (2026-12-26, `examples/replay`, over
the owner's own `silence` take, scaled; RMS levels, the first 1.5 s):

| Case | On the needle |
|---|---|
| Alone, all six strings, −20 and −40 dB of full scale | Its note after 12 to 18 ms, 98 % of the time |
| Room at −60 dBFS, harmonic at −42 | Its note, 92 to 95 % |
| Room at −53, harmonic at −42 | Low E: blank 79 %. D: its note 69 % |
| Room at −53, harmonic at −47 | Blank 70 % |
| Room at −47, harmonic at −42 or under | Nothing: the gate never opens |
| The open string rings on 12 dB under it | Its note 76 to 81 %, else the open string |
| The open string rings on 6 dB under it or louder | The open string |

- **So the likely cause is the level:** the Redmi has measured that room at −52 to −55 dBFS (`T-039`), and a harmonic is far softer than an open string. Not proven: nobody has recorded one.
- **The gate opens 10 dB over the floor.** Lowering that lets the room in (`T-039`, `adr/0046`). The clarity floor is the other suspect, as the gate was open in the blank cases.
- **The open string under it is a true reading of a sound whose period is the open string's.** What the player expects is another matter, and is the owner's to decide.
- **The screen says "Listening. Play a string." all the while.** `too quiet` (`T-033b`) would at least say that something was heard.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [ ] The owner's harmonics at the 5th, 7th and 12th frets, on a low, a middle and a high string, recorded with `just capture` in the room they tune in, and one or two of them
      fixtures under `adr/0037`.
- [ ] Each shows its note for most of its first second, or the ADR says why it cannot and the screen says so.
- [ ] No recorded fixture changes, nor the room and hum tests of `T-039`, or the change is recorded.

## Out of scope

Pinch harmonics (`AUDIO_ENGINE.md` §2 has them). Naming the string a harmonic belongs to.

## Implementation notes

## Verification performed
