---
id: T-042
title: A 7th-fret harmonic shows its note
status: blocked
milestone: M3
owner: claude
created: 2026-12-26
---

**Blocked on the owner playing harmonics on the Redmi** (since 2027-01-01). The code is done (`adr/0052`) and judged on their recordings; whether it
feels right at the 5th, 7th and 12th frets is theirs to say.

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

- [x] `just verify` passes; all six CI jobs green.
- [x] One or two of the owner's harmonics are fixtures under `adr/0037`, 5th and 12th fret among those tested. Three are.
- [x] Each pluck of a 7th-fret harmonic shows its note within 150 ms and for most of its first second, or the ADR says why it cannot.
      It does on most; `adr/0052` has every pluck, and why one of the D string's is at 38 %.
- [x] The two chord tests above, the recorded fixtures and the tests of `T-039` hold as they are. Three ukulele fixtures read better.
- [ ] The owner has played harmonics at the three frets on the Redmi.

## Out of scope

Pinch harmonics (`AUDIO_ENGINE.md` §2 has them). Naming the string a harmonic belongs to.

## Implementation notes

Decision: `adr/0052`. What this file said before the work, and what was found:

- **The case it describes, no fundamental and no octave, was the smaller part.** On the D string most withheld frames read 220 Hz, half the
  harmonic, and were held back by the chord's latch, which asks for a repetition a harmonic over noise does not give.
- **The high E's was the same cause,** not another one: its frames were held by the same latch. It gained least (the first pluck, 59 to 73 %).
- **The trial broke the chord tests** because it measured the share in the range's own window, where two strings are one peak.
- **Left as it is:** in the last 100 ms of a note's decay, a chain that *starts* there can read a harmonic an octave low with its octave known (5 frames
  before one pluck). The harmonics' test judges from the pluck on for that reason.

## Verification performed

2027-01-01, Fedora 45, rustc 1.101.0.

- **The new tests fail on the old code:** the harmonics (435 ms and 49 % of the second on the D string's, now 122 ms and 86 %), the ukulele's octave, and the phone set's octave gate.
- **All sixteen single-string takes, old against new,** pluck by pluck: `adr/0052` has the table. `just replay` shows any one of them.
- **Cost:** `chain/analysis`, `chord`, `strum` and `weak`, three alternating runs each: +0.7, +0.3, +1.5 and +0.2 %.
- **On the Redmi:** `just test-android-device --release` passes: no block dropped in a minute, and its own A4 locked in 840 of 840 readings.
  `just bench-android`, slowest cores: a note 8.5 % of a core, two strings 7.9 %, a strum 8.6 %, a weak low E 10.8 %. On 2026-12-24 they were 9.6, 9.1,
  and 12.2 % for the first, second and last, with an older compiler and a warmer phone. Not saved as the baseline: the phone reported thermal pressure.
- **The dev flavour with this code is on the Redmi,** a profile build, for the owner to play.
