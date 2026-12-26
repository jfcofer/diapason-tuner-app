# 2026-12-26 — t-033a-in-tune-comes

**Agent:** Claude Code (Opus 5.6)  **Task:** T-033a, T-032  **Milestone:** M3

## Done
- The lock judges the median of 250 ms on the note the needle shows (`adr/0049`). The low E through the phone goes from never locked to 55 % of the time it is shown.
- The sweep is asymmetric, the note smaller, the string a third of the way in and drawn as a long exposure. A lock sends one wave of light along the sweep.
- Whole cents, which do not flicker between two.
- What the tuner is doing stands in the note's place while there is none, and the microphone's button is centred: the owner's suggestions.
- `tests/recorded.rs` tunes every plucked fixture to its own pitch and holds the lock to floors. `TESTING.md` now asks for recordings wherever something judges a note.

- The screen bridges the needle's blanks of up to 150 ms all through a note.

## Tried and abandoned
- **Bridging only an attack's blanks** (2026-12-25), to be strict about never showing an old note. The log of the owner's own playing showed a ringing G3 cut
  into pieces of 0.4 s. Read the phone's log after a person plays: it had the answer.
- **A grace of 60 ms for stray frames in the lock:** any good frame renews it, so a string 6 ¢ off locked on 17 of 18 tries.
- **An exit 1.5 ¢ past the tolerance with the median:** fewer false locks on one fixture, but 2.6 drops a note on the owner's takes instead of 0.7.
- **Easing the strobe to a stop once locked:** proposed, and turned down by the owner.

## Surprises
- Studio recordings lock 68 % of the time under the old rule. Asking them alone would have hidden the fault: only the phone's takes show it.
- The analyzer had a second fault under the first: one raw frame of another pitch class reset the lock.
- `adr/0047`, a day old, argued from a synthetic tone's wobble. The same habit as in the gate and the lock.

## Left for next session
- `T-042`: the owner's 7th-fret harmonic showed nothing. Synthetic ones over their own room noise pointed at the level. Their recordings, an hour later, showed a loud and
  clean partial that the chain withholds as two strings struck together. The fourth time in this task that a synthetic sound misled.
- The owner's word on the second version, then the lifecycle rows and `just bench-android` with the phone charged. The lock costs 0.18 µs a frame on the host.
