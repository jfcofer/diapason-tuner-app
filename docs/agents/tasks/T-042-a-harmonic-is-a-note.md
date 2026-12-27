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

Read: `docs/AUDIO_ENGINE.md` §3 (two strings ringing, fifths and strums), `docs/adr/0033`, `docs/adr/0034`, `docs/adr/0038`, `adr/0037` for recordings, and in
`rust/crates/dsp/src/chain.rs`: `struck`, `chord`, `one_string`. It is `dsp` work, so its plan needs the owner's approval first.

A 7th-fret harmonic is the string's third partial: B3 on the low E, an octave and a fifth up. **The owner recorded three** on the Redmi on 2026-12-26 (`harm7_e2`, `harm7_d3`,
`harm7_e4`, in `~/.local/share/diapason/captures/2026-12-26/`; 5, 7 and 6 plucks found in them).

- **Two more, not looked at yet:** `harm5_a2` and `harm12_e2`, in the same folder.
- **They are not soft.** They peak at −6 to −8 dBFS, and on most of the plucks the third partial stands 20 to 50 dB over the others. The first guess here, that the gate or the noise hid
  them, was made from synthetic ones and was wrong.
- **The chain takes them for two strings.** What is left of the open string makes a frame read at its period, where neither the fundamental nor the octave sounds and the third partial
  does. That is what `struck` calls two strings struck together. The frame is withheld, and so is every later one until a note repeats at twice its period
  (`REPEATS`, 0.975), which a harmonic over a room's noise often does not. On the D that is 23 % of all frames; on the low E, 8 %.
- **Share of the first second after a pluck that shows the harmonic,** pluck by pluck:

| | Now | A trial, not in the repo |
|---|---|---|
| Low E | 29, 62, 90, 94, 97 % | 81, 83, 94, 92, 97 % |
| D | 2, 46, 49, 9, 84, 67, 100 % | 9, 58, 68, 31, 91, 67, 100 % |
| High E | 59, 89, 75, 64, 82, 76 % | 80, 87, 80, 64, 82, 76 % |

- **The trial:** a third or fifth partial with 80 % of the frame's power is one string, and is the note. No open string of the owner's takes reads worse by more than a point. **It fails
  `two_strings_ringing_show_no_third_note` and `two_strings_struck_together_from_silence_show_no_third_note`:** a loud string over a soft one holds as much. The open question is
  what tells the two apart: a harmonic's frequency is a whole multiple of what is left under it, to a few cents, and it starts with it.
- **The high E's harmonic, 989 Hz,** often gets no estimate at all, and shows because the needle is held. That is another cause, not looked into.
- **An open string that rings on within 6 dB of the harmonic reads as the open string** (synthetic). It is a true reading of that sound. What a player expects is the owner's to decide.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [ ] One or two of the owner's harmonics are fixtures under `adr/0037`,, 5th and 12th fret among those tested.
- [ ] Each pluck of a 7th-fret harmonic shows its note within 150 ms and for most of its first second, or the ADR says why it cannot.
- [ ] The two chord tests above, the recorded fixtures and the tests of `T-039` hold as they are.

## Out of scope

Pinch harmonics (`AUDIO_ENGINE.md` §2 has them). Naming the string a harmonic belongs to.

## Implementation notes

## Verification performed
