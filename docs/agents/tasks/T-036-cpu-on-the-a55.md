---
id: T-036
title: Bring the tuner's CPU on an A55 within budget, or change the budget by ADR
status: done
milestone: M2
owner: claude
created: 2026-11-02
---

## Goal

`chain/analysis` costs 13.4 % of an A55 against a target of 8 %, and `chain/chord` 15.9 % against a fail line of
15 % (`T-026`). `AUDIO_ENGINE.md` §1 cannot stay as it stands while the code does this. Either the cost falls, or
an ADR says what the budget means and why.

The figures move with conditions: one cooler pass read 12.5 % and 14.3 %, so the chord sits about on the line.

## Context

Read: `T-026`, `docs/adr/0028`, `docs/AUDIO_ENGINE.md` §1, `rust/crates/dsp/benches/chain.rs`.

- **Where 1338 µs per 10 ms goes, held in High** (arithmetic from frame costs, not a profile): Low verifier
  2 × 235, High 4 × 106, Mid verifier 4 × 48, the filters 163. Held in Mid, the same sum is about 8.3 %.
- **Hops are not the cheap lever.** Doubling High's hop adds 7.5 ms to its ledger line (one hop, two of smoothing):
  87.7 ms against a target of 85. Mid would reach 116 against 110.
- **Options to weigh:** run the Low verifier on fewer frames, though `adr/0038` gives Low the last word on an octave; cut the filters,
  which cost 4.5 × as much on an A55 as an A76, where the rest cost about 3 ×; or judge the budget differently.
- **`chain/weak`** is new: a held low E with weak odd partials. On the host it costs twice `chain/analysis`, so a real
  low E may be the worst single note.
- **The bench cannot settle it alone:** it omits `Front` and everything above `dsp`, which add load, and it
  presumably holds the core near its top frequency, which real load would not. `T-031` can measure the real thread.

## Acceptance criteria

- [x] `just verify` passes; all six CI jobs green.
- [x] `just bench-android --save` after `T-035`, recorded here, with temperature and screen state controlled
      and stated, and enough repeats to show the spread at those conditions.
- [x] Each option's saving is measured, not estimated, and what it costs in latency or accuracy is recorded.
- [x] The owner's decision is an ADR, and `AUDIO_ENGINE.md` §1 agrees with it and with the code.

## Out of scope

The analysis thread itself (`T-029`). Pinning a thread to a core, unless an ADR chooses it.

## Implementation notes

The decision and the figures are `adr/0039`. Three changes, a commit each: a shorter FFT, FIR sums in lanes, and one pass for
`partial_near`'s nine frequencies. The owner decided on 2026-12-24, before the measurement, to accept anything between the
target and the fail line, and to stop over it.

- **The context above missed the cheapest lever.** It listed what costs time, not what the time buys: over half of Low's
  transform was padding.
- **"Each option's saving is measured":** the filters were. The Low verifier's is its frame cost, read off the same bench. `f32`
  was not measured on the phone.

## Verification performed

- **Readings:** `just replay`'s output for the owner's 17 takes from three home ranges, 51 files, is byte-identical before and
  after. `dsp`'s 162 tests pass with no threshold touched. A test holds the shared pass to each frequency alone, bit for bit.
- **Phone:** Redmi 23117RA68G, Android 16, 2026-12-24. Old and new binaries alternated on the A55 cluster (`adr/0039`'s table), then
  the full `just bench-android --save`: three runs a set, 37 to 41 °C skin, screen on after the first run began, on USB power.
- **The phone said thermal status 3 throughout.** `T-026`'s run said 0 at 41 °C. The A55s reached 1.8 of their 2.0 GHz when read.
