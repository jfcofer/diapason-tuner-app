# 0053 — While two strings ring, a multiple of their common period is no note without its fundamental

**Status:** Accepted · 2027-01-01

## Context

A real low E and A struck together showed A1, which neither plays, on 618 needle frames of a 10 s take (`T-023`). `adr/0034` withholds
a reading that sounds neither its fundamental nor its octave. It did: for 300 ms the chain read 27.4 Hz, the true common period, and
showed nothing. Then the reading moved to 54.8 Hz, twice that. The A string sounds there an octave up, so the test passed, the reading
repeated, and it locked.

**No frame can tell.** The E's odd partials fade first. By 1.8 s the sound is 110, 164 and 219 Hz: what an A1 whose fundamental a phone has
removed sounds like.

## Decision

- **The chain remembers the longest common period it read** of two strings struck together, for as long as they are taken to ring.
- **A whole multiple of it, within 25 ¢, is a note only if a partial sounds at its own frequency.** A string there has one.
- It is forgotten when another note locks, a string sounds at the reading, or the gate closes, as the rest of the latch is.

This adds to `adr/0034`, which stands.

## Consequences

- **The real fourth:** A1 on 28 needle frames of that take, from 618, and on none of the cut that is now a fixture. The slow strum: 9, from 61.
- While both strings ring the needle mostly shows nothing, which is the owner's decision for two strings struck from silence (2026-10-31).
- No other recording changes by it.
- **A fifth is not helped.** Its common period sounds 2f and 3f from the start, so it is never withheld, and there is nothing to remember. A
  real A2 and E3 still shows A1 on 152 frames. `T-023` keeps that.

## Options rejected

- **Power halfway between the reading's multiples,** where the E's odd partials fall. It is there on most frames and gone on the ones that lock:
  A1 stayed on 552 frames. Low enough to help, it blanked real low E's as they were plucked.
- **Withholding A1 whenever its fundamental is missing:** a phone removes a real one's.
