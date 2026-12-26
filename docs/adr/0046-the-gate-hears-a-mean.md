# 0046 — The gate learns and closes on the mean level of 100 ms, and opens on one block

**Status:** Accepted · 2026-12-25 (the owner accepts shorter note tails, up to 0.9 s, 2026-12-25)

## Context

`PRODUCT_SPEC.md` §2 says that ambient noise raises the gate. On the Redmi a hum was shown as a note for as long as it lasted, and
the screen never slept (`T-039`). The cause was not only the hum.

The gate judged each 10 ms block alone. Its floor was the *quietest* block of the last 2 s, and *any* block over the close threshold,
which sits 4 dB over that floor, restarted its 250 ms hold. A room's energy is so low in pitch that 10 ms hold about one period of
it. The blocks of the owner's room spread from 5.6 dB under their median to 5.8 dB over it (30 s, `T-026`), so the close threshold lay
below the room's own level. From about −55 dBFS up the gate, once opened, never closed again, even when told that nothing had a pitch.

A room loud enough to open the gate by itself was to be learned once the analysis found it *unpitched* for 2 s. It never was. Any pick of the
detector restarted those 2 s, shown or not, and so did the chord test, and noise gives one of them every second or so.

Every test passed, because they used white noise, whose level hardly moves from one block to the next and which has no pitch at all.

## Decision

- **The floor learns the mean level,** the mean power of the last 100 ms, instead of the level of one block.
- **An open gate restarts its hold** when a block reaches the *open* threshold again, or while both the block and the mean level are at the
  *close* threshold or above.
- **A closed gate opens on one block,** as before, so no onset waits. Margin, hysteresis, hold and limits do not move.
- **Unpitched means that nothing was shown for 2 s.** A pitch found and withheld does not count. A note held over a chord is shown, so it does.
- **Tests of a room use `synth::room_noise`,** which spreads as the owner's did. White noise stays for what it does test.

## Consequences

Through the shipped chain, over the owner's takes of 2026-11-02, before and after:

| | Before | After |
|---|---|---|
| Synthetic room at −62 to −52 dBFS, or humming at −55: closed after each note | never from −57 up | within 0.5 s |
| Synthetic room at −55 to −40 dBFS under a note as the tuner starts, through the whole chain | never, from −53 up | 2.3 s after it, 4.0 s at worst (40 runs) |
| The Redmi in the owner's room at −53 dBFS, after a note | stuck on "Finding the note…", screen on | listening at once, screen free to sleep a minute later |
| First needle, in every take | | the same frame |
| Last needle on the right note: E2 (4 takes), A2, G3, B3 | | the same frame |
| The same: D3, E4, and A2 with E3 | 7.5, 3.8, 9.8 s | 6.8, 3.6, 9.1 s |
| Last needle of a slow strum | 7.0 s | 5.2 s |

- **A note's tail can leave the screen up to 0.7 s sooner,** once it has sunk into the room. The owner accepted up to 0.9 s. The slow strum
  loses 1.8 s, at −58 dBFS and under the room, where the needle flickered between A2 and A1.
- **A sound that rings for 2 s with nothing to show closes the gate,** as a strum from silence may. No take and no test lost a reading to it.
- Of the 1,234 lines the chain's and the recordings' tests print, latency and accuracy included, only the loud room's two moved.
- **Still open** (`T-039`): a *pitched* hum that starts while the gate is open, or one over −50 dBFS as the app starts. The floor does not
  learn from a pitch, or a held note would close the gate on its player, and a bowed note is as steady as a hum.

## Options rejected

- **50 ms,** as first planned. In a model, over 18 openings of the real room, the gate took up to 1 s to close; over 100 ms, never more
  than the hold. The tails are the same.
- **Closing on the mean level alone:** a gap between two notes would then count as played for up to 100 ms more.
- **A larger margin or hysteresis:** the first makes a soft note fail to open the gate, the second makes it stay open longer.
