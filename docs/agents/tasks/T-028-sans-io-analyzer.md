---
id: T-028
title: Analyse the ring's blocks, sans-IO, and publish a reading
status: done
milestone: M3
owner: claude
created: 2026-11-01
---

## Goal

Turn `T-027`'s blocks into pitch readings with no thread of its own, so the whole path is testable
offline. `engine` gains an `Analyzer` whose `pump()` drains the ring, as `session`'s `Supervisor` is a
sans-IO state machine with a driver around it.

## Context

Read: `docs/AUDIO_ENGINE.md` §2–§3, `docs/adr/0022`, `docs/adr/0028`, `docs/adr/0032`,
`rust/crates/dsp/src/chain.rs` (`Analysis`, `Frame`), `rust/crates/engine/clippy.toml`.

- **The thread cannot live in `engine`:** its `clippy.toml` bans `thread::sleep` and `Instant::now`
  crate-wide, suppressions are rejected, and `chain.rs` and `adr/0032` assumed otherwise. Correct them.
- `Analysis` is built off the RT path from the first block's rate. A gap in `frame` pushes zeros as
  `GateState::Closed`: it keeps `Frame.end` on the stream clock and resets the guard, since `Analysis`
  has no `reset`.
- **`unpitched`** returns to the callback by a `triple_buffer<bool>`: level-based, latest-wins.
- **Readings** reach `Engine` by a second triple buffer. `EngineSnapshot` keeps its single writer.
- **The reading carries:** `end`, rate, raw and display Hz, clarity, octave, held, gate, and two running
  phase integrals, `cycles += f · Δframes / rate`, one over raw and one over display, per analysed
  frame. Integrating in Dart from 60 Hz snapshots would discard most of the 400 frames/s (`T-032`).
- **`engine` gains `adr/0021`'s panic denials**, as `dsp` and `session` have.

## Acceptance criteria

- [x] `just verify` passes; all six CI jobs green.
- [x] Offline: a sine through callback, ring and `pump()` reads within ±0.5 ¢ at both rates, and a
      recording from `fixtures/` matches what `tests/recorded.rs` gets from `Analysis` directly.
- [x] Noise above the gate raises it through the returned `unpitched` flag.
- [x] An overflow keeps `Frame.end` on the stream clock and does not show a wrong note.
- [x] Sampled at 60 Hz, a reading shows no flicker that the 400 Hz frames did not have.
- [x] Phase integrals advance by `f · t` within a stated tolerance on a steady tone.
- [x] `T-027`'s ADR covers the analyzer and who owns what.

## Out of scope

The thread and cadence (`T-029`). The FFI (`T-030`). The note the reading is nearest: Dart's (`T-031`).

## Implementation notes

`engine/src/analyzer.rs`; the decisions are `adr/0040`.

**Deviations from the context above:**
- **A gap feeds a fixed 110 ms of silence, not its own length.** A short gap would have left the old note in the window, and a
  long one would cost a late thread more time. `Frame.end` is not used as the stream clock: each frame is placed by its block.
- **A phase integral carries the samples it covers.** A frame without a pitch adds no cycles, so `Δframes` from the stream
  would have read one missing frame of an E4 as almost a whole turn of the strobe. `T-032`'s law uses `Δsamples`.
- `adr/0032` said the engine owns the thread; it stays as written, and `adr/0040` says who does.

## Verification performed

- `engine/tests/tuner.rs`: sines from 41.2 to 1318.5 Hz within ±0.5 ¢ at both rates, raw, needle and both integrals, through
  irregular callbacks. `phone_e2`, `steel_a2` and `ukulele_g4` read exactly as `Analysis` alone reads them, frame by frame.
- A room over the gate's threshold raises it through the returned flag. A held note sampled at 60 Hz never blanks.
- After a gap, every frame equals a chain's that never heard the note before (`analyzer::tests`). A note that fades out, a gap
  and a new rate each clear the reading. Each of these tests was seen to fail with its bug planted.
- **Not covered:** an input underrun, which `audio_io` hides. `T-029` has it as a criterion.
- **Overflow:** a one-second stall under four notes. The clock never runs back, and no frame shows another note. At 110 Hz the
  estimate is within 5 ¢ 43 ms after the sound resumes and the needle after 48, inside §1's ledger.
