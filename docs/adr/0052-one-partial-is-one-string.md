# 0052 — A frame that is one partial is one string: a harmonic shows its note

**Status:** Accepted · 2027-01-01

## Context

Many guitarists tune by the harmonics at the 5th, 7th and 12th frets. On the reference phone the D string's at the 7th took up to
0.6 s to show, or never stayed (`T-042`). Touched at a node, a string sounds one partial and hardly another. Two things went wrong:

- **The period was too long.** What is left of the open string, and the room, make two or three of the harmonic's periods a little more
  periodic than one. `Mpm` picks that, and the reading has no fundamental: two strings struck together (`adr/0034`), or an octave low.
- **Nothing could prove it was one string.** With two strings taken to ring, a reading has to repeat at twice its period
  (`REPEATS`, 0.975). Over a room's noise a harmonic at 0.98 clarity often does not.

## Decision

- **A partial with 80 % of the frame's power (`LONE_SHARE`) is alone, and is the note,** if nothing says that a string sounds under it. No
  second string is then within 6 dB. Multiples 2 to 8 of the reading are looked at.
- **Two windows have to agree.** The range's own, which is quick, gives the share. Low's has to hold half of its power in the same partial
  within 25 ¢. In High's 19 ms, two strings a fourth apart are one peak. Low's 100 ms takes them apart.
- **The third partial says whether a string is under it.** Where the second holds 80 %, a low E through the phone has 2 to 5 % of its power at
  its third (median, six takes), and a harmonic under 0.1 %. The fundamental does not tell: both can have 1 %.
- **Such a frame is one string without repeating,** so a chord's latch does not hold it back.
- **With another note locked, a multiple is not looked for.** Two strings ring at multiples of a common period too (`adr/0033`).

This adds to `adr/0033`, `0034` and `0038`, whose rules stand.

## Consequences

Share of the first second after each pluck that shows the harmonic, over the owner's whole takes:

| | Before | Now |
|---|---|---|
| 7th fret, D | 47, 50, 13, 84, 61 % | 84, 87, 38, 91, 58 % |
| 7th fret, low E | 29, 63, 90, 94, 97 % | 69, 75, 94, 95, 94 % |
| 5th fret, A | 81, 91, 85, 26 % | 82, 92, 85, 83 % |
| 12th fret, low E | 92, 97, 97, 96 % | 93, 97, 97, 96 % |

- **Two plucks of the D string stay poor** (38 and 58 %): a tone at 162 to 166 Hz holds up to 28 % of the power with them, most likely the low E
  ringing along. Two strings do sound there. A last pluck, 0.2 s before the take ends, was shown by the needle's hold and is now blank.
- **Open strings read as before:** eleven takes, within two needle frames, and the high E better (57 more right).
- **A fading ukulele E4 no longer shows E3,** on 40 frames of the recorded fixture. 23 of the 26 older fixtures are the same frame by frame.
- **Cost:** 0.2 to 1.5 %, within the noise of the host's bench. The NSDF at each multiple rules out nearly every frame for free.
- **Limits.** One guitar, one phone, one room. An open string that rings on within 6 dB of the harmonic reads as the open string.

## Options rejected

- **The third and fifth partial alone, where the fundamental and the octave are missing** (the first trial): most withheld frames read at *half* the
  harmonic's pitch. It gained next to nothing.
- **The share in the range's window alone:** it took A2 and D3 for one string, and broke the chord tests.
- **The share in Low's window alone:** safe, and late by the pluck's own noise.
- **The fundamental as the sign of a string:** a low E showed E3 on up to 1,093 frames of a take, from 148.
- **60 %:** a fourth showed a third note. From 70 % on the chord tests hold.
