# 0038 — A reading less periodic than its double is half a period: the odd partials decide

**Status:** Accepted · 2026-12-24

## Context

`Mpm` takes the first NSDF peak within 0.9 of the highest (`adr/0005`), so that a note is not read an octave low. At half
its period a string's NSDF is `(E_even − E_odd) / E`. When its odd partials hold under about 5 % of its energy, that
passes 0.9, and `Mpm` reads the string an octave high.

A guitar's low E through a phone does this (`T-026`): the NSDF at half its period passed 0.9 of the peak on 20–75 % of
the frames of five takes in six. **Mid, which sees the whole period, read E3,** handed the chain to High, and then, as
High's verifier, read the same E3 and made its octave *known* (`adr/0029`). Every range agreed, and all were wrong.
`adr/0031` had recorded the mechanism at 107–150 Hz as a gap. The library's steel G3 did it too, on 142 frames outside
the window its test judges.

## Decision

- **A reading whose clarity is under 0.98 of the NSDF's peak at twice its period (`HALF_PERIOD`) is suspect.** A note is
  as periodic at its period as at twice it: the median over the takes and the library is 1.00.
- **The odd partials of the note an octave below then decide.** The even ones are the reading's own. In Low's window,
  whichever range asks:
  - the fundamental sounds, or the third and the fifth: **a string is there, and the reading is that string**;
  - the third alone: a hint. **The reading stands, with its octave `ambiguous`,** and as a verifier it vouches for none.
    A fifth's upper string sounds there too (A2 and E3 over A1);
  - neither: two unrelated sounds, and nothing changes.
- **A verifier vouches for an octave more strictly than a frame is suspected:** not if the frame is at all more periodic
  an octave below and a string sounds there. Low, with the longest window, overrules Mid.
- **An octave is known only if the range taking over could test it too.** Mid's first frame of an E3 was known, and
  High's next was not.
- **A string left ringing an octave below is told apart by history alone.** It sounds the same partials. If the guard
  heard the upper string enter (`RISE`), the reading stands, and is vouched for once it has stood for 250 ms.
- **The doubt is shown, not remembered.** The guard still locks a doubted note: a fifth's lower string is always
  doubted, and the chord rules need it locked (`adr/0033`).

**This supersedes in part `adr/0029`:** a verifier reading the estimate itself is no longer enough to make its octave
known. The rest of 0029 stands.

## Consequences

- **The low E:** over six takes, needle frames showing E3 as known went from 1,736 to 0. Four of 20,041 frames
  still have another octave as a known estimate, which the needle does not show (`T-035` has the table).
- **Synthetic:** a steady low E with weak odd partials showed E3 as known for as long as it rang (533 frames), and now
  never does, from any home at both rates. From 107 to 150 Hz the wrong octave ends by 23 ms, where it ran to 65.
- **Real chords:** no take shows more known third notes. The fourth is not fixed (`T-023`): it still shows A1, less often
  as known (552 frames, from 661). The fifth's needle is blank a little more (1,428 frames, from 1,352).
- **Cost:** within noise on `chain/analysis`, `chain/chord` and `chain/strum`, and about 10 % less on a weak low E
  (`chain/weak`), which no longer bounces between ranges. The raw NSDF at the two lags rules out most frames for free.
- **Limits.** The threshold was reasoned from periodicity and checked on the takes that showed the bug: there is no
  second guitar, phone or room. An E2 whose odd partials fall under about 1 % is an E3 to this rule.

## Options rejected

- **Raising `Mpm`'s 0.9.** It trades this error for its opposite on every other note, and no value separates the two.
- **The NSDF alone.** It trips on 3–12 % of the frames of three true notes (A2, G3, E4).
- **The third partial as proof.** The real fifth then showed A1 as known on 798 frames, from 41.
- **The fundamental as the only proof.** Room noise hides it: 415 wrong frames stayed.
- **The short window that just resolves the partial.** It ran a ukulele's body tone and a sympathetic C4 into a G3.
- **Trusting "came from an octave below" at once.** A misread low E creates that history itself.
