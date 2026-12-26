# 0047 — One string that coils into the strobe, turned by the cents, on the audio clock

**Status:** Accepted · 2026-12-25 · revised on its branch, 2026-12-26, after the owner played it

## Context

`T-032` left open what turns the strobe, how fast, and which way. `DESIGN_SYSTEM.md` said Hz in one place and cents in another. The owner
wanted a listening state worth looking at, with a good way from it to the strobe, and liked a string best.

## Decision

- **One object.** At rest the display is a straight string. A note pulls it to the left and bends it into the two-band sweep, and the loops it swings in
  become the segments.
- **It is upright.** The sweep's leftmost point has a vertical tangent, so the string has only to move aside and curve; a level one would have to turn as
  well. It is about as long as the sweep, and sharp and flat become up and down. It stands a third of the way in: at the edge it read as a border.
- **The sweep is asymmetric,** as the owner chose for `T-033`: more than a quarter turn over the top and off the right edge, less than one below, open at the lower
  right. The first version ran almost all the way round, and the note filled it.
- **The rate follows the cents, not the hertz:** 1.5 periods of the inner band a second × tanh(cents / 12). In hertz a cent is 0.018 Hz on a
  low B and 0.76 Hz on a high E, so the bass would hardly move. It is linear near zero, about an eighth of a period a second for 1 ¢, and has
  no dead band: only the pitch stops it.
- **Its ceiling is the outer band's,** whose segments are half as long: three pass a point in a second. That is WCAG 2.3.1's limit for
  flashes, and far under the rate at which a screen would show it turning backwards.
- **Both bands move together.** The outer one at twice the speed, the other option of `T-033`, would need half the ceiling, and with it half
  of what 1 ¢ shows.
- **Sharp is up,** which on this arc is clockwise.
- **It integrates the raw pitch,** `T-028`'s sum over every frame, and the needle's only while two strings ring (`held`). The needle lags, and would keep the
  strobe turning after the peg has stopped. On the owner's nine notes the raw pitch, tuned to each string's own, swings the strobe less than the
  needle does on eight. A pitch an octave off is folded back.
- **A lock does not stop it** (owner, 2026-12-26). A real string wanders by a few cents as it rings, so its strobe creeps even in tune. The lock says *in tune* with
  colour, the closed bands, a wave of light and the words, and the strobe goes on telling the truth.
- **`StrobeClock` places it by `end`,** 30 ms behind the newest reading, between two that are both there. It never guesses ahead, slews by 1 %
  at most, and stands still without readings. A frame's vsync says only how much time has passed.
- **The string's own movements run on the frame clock.** They measure nothing: the coil, the tremble (from the input's RMS), the glint, the lock's
  change. The note and its cents never wait for them. How long things last, such as the 3 s the strobe waits for another note, is counted on
  the audio clock.
- **One fragment shader draws all of it,** with a curvature that stays exact down to zero. Its assets sit under `lib/` and are named by their
  `packages/` key, or a package's own tests could not load them.

## Consequences

- The strobe trails the needle by up to 30 ms. The latency ledger (`AUDIO_ENGINE.md` §1) is about the needle, which does not wait.
- Readings in uneven pairs, as on the Redmi, turn it within 2 % of steady (`strobe_clock_test.dart`).
- Two notes more than about 30 ¢ off look equally fast. The number says how far.
- Reduced motion swaps the string for a still arc whose length is the error, behind a fade.
- **This silhouette is closer to Peterson's** than the first. `T-033`'s limits on trade dress hold: the string, the rounded segments, their counts, the palette and
  the serif are ours.

## Options rejected

- **Easing the strobe to a stop once locked:** calmer, and what a consumer app would do. The owner chose the truth.
- **A string beside a separate strobe:** two things to look at, and a cross-fade between them.
- **Six strings, the played one lit:** it has to know the note before it can move, and it assumes a guitar. It belongs to presets.
- **The string itself as the display:** a thin curve's drift cannot show 1 ¢.
- **Turning by the latest cents × the time of a frame:** it looks the same while readings flow, and is wrong in how far it went whenever they do not.
- **A `Path` painter:** some 80 tessellated paths a frame, and no soft ends or glow without a blur. It was the fallback had the shader not loaded
  in a test, not drawn the same image twice, or not kept 60 fps on the Redmi.
