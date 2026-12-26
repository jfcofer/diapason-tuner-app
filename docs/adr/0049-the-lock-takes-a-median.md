# 0049 — The lock judges the median of a quarter of a second, on the note the needle shows

**Status:** Accepted · 2026-12-26 (the owner kept the ±3 ¢ tolerance and approved the rule, 2026-12-26)

## Context

The owner played the first real tuner screen (`T-033a`) and hardly ever saw *in tune*. `adr/0032` asked for 250 ms of consecutive frames of
`frequency_raw`, each within the tolerance and each clear. There are 200 to 400 a second, and one that was not started it again. The analyzer did
the same on one frame of another pitch class.

A plucked string does not hold still like that. On the owner's takes of 2026-11-02 its pitch is about 3 ¢ sharp 0.3 s after most plucks, then wanders by
1 to 5 ¢, with stray frames far beyond. The soft low E through the phone, tuned to its own pitch, was locked for **none** of the time it was shown.

No test saw it. The lock's tests used steady tones, and studio recordings, on which the old rule still locks 68 % of the time, were never asked. It is the
gap that hid the gate's fault (`adr/0046`).

## Decision

- **The median of the last 250 ms decides.** The note locks when it is within the tolerance, ±3 ¢ by default as before, and at least 60 % of those frames
  are clear.
- **It unlocks 3 ¢ past the tolerance,** not 1.5, or when fewer are clear.
- **The needle names the note, the estimate gives the cents** (`lock::NoteLock`). The needle does not follow a stray frame, and the estimate does not
  lag. An octave between the two is the same note. The step lives in `dsp`, so the recorded tests and the engine run the same one.
- **It is held to recordings:** `tests/recorded.rs` tunes every plucked fixture to its own pitch, and off it. The floors are a row of `AUDIO_ENGINE.md` §1.

## Consequences

Share of the time a note is shown for which it is locked:

| | In tune | 2 ¢ off | 6 ¢ off | 10 ¢ off |
|---|---|---|---|---|
| 22 plucked fixtures, before | 0.68 | 0.52 | 0.02 | 0.00 |
| 22 plucked fixtures, now | 0.84 | 0.77 | 0.09 | 0.00 |
| The low E through the phone, before | 0.00 | 0.00 | 0.00 | 0.00 |
| The low E through the phone, now | 0.55 | 0.46 | 0.21 | 0.01 |

- **A string that settles flat can keep a lock its attack earned.** `steel_b3` at 6 ¢ flat is locked for 90 % of the time: it starts within the tolerance and ends just inside
  the exit. With an exit of 1.5 ¢ that is 24 %, but on the owner's nine takes a note then drops its lock 2.6 times instead of 0.7, and the screen
  flickers. The cents and the strobe go on showing the 6 ¢.
- A stray half of the frames can no longer stop a lock, and a real change of pitch takes about 125 ms to end one.
- The word on the screen (`Intonation`) takes the same exit, and the screen bridges the needle's blanks of up to 150 ms. The owner's notes have 7 to 15
  of them each, and the first version cut a ringing G3 into pieces of 0.4 s. That covers 81 of 87. Another note shows at once, but until it does the
  old one stands in for it, for under 0.1 s on most.
- `lock` now keeps 128 frames, and counts them on each one.

This replaces the lock in `adr/0032`. Its needle stands.

## Options rejected

- **±5 ¢, as some consumer apps have it:** a string in tune is locked a little longer, and one 6 ¢ off is called in tune about half the time. The owner kept ±3.
- **A short grace for stray frames:** any single good frame renews it, so a string 6 ¢ off locked on 17 of 18 tries.
- **The needle's cents:** it lags the string by up to 3 ¢, which is the whole tolerance.
- **A longer median, 400 ms:** steadier, but *in tune* then comes almost half a second after the string is.
