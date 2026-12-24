---
id: T-029
title: Give the analyzer a thread, and rebuild it with every stream
status: in-progress
milestone: M3
owner: claude
created: 2026-11-01
---

## Goal

Run `T-028`'s `Analyzer` on a real thread owned by `session`, rebuilt with each open under
`adr/0022`'s replay rule, and publish readings at the tuner's 60 Hz (`adr/0028`).

## Context

Read: `docs/adr/0022`, `rust/crates/session/src/{driver,supervisor}.rs`, `docs/ARCHITECTURE.md` §4.

- **`driver.rs`'s `PUBLISH_INTERVAL` couples the tick to publishing, at 33 ms.** Separate them, or the
  ledger's 16.7 ms snapshot line cannot hold.
- **`T-027` and `T-028` left it one call away** (`adr/0040`): open with `Engine::prepare_tuner`, move the `Analyzer` to the
  thread, call `pump()`, read `Engine::reading()`. `EngineSnapshot::analysing` and `blocks_dropped` go up with the snapshot.
- **An input underrun is invisible to the analyzer** (found in `T-027`'s review). `audio_io`'s `read_input` pads a short read with
  zeros, so the block looks whole: 96 zeros in a held note bent the needle by up to 130 ¢. `CallbackInfo` should say how many
  input frames are real, and the tap should start a gap after them.
- **`dsp::lock` has no owner yet.** It needs every frame and the cents from a target only Dart knows. `T-031` needs it; settle here
  whether the analyzer runs it, so that `T-030`'s reading has its field.
- **A phone whose native rate is neither 44.1 nor 48 kHz** has no tuner today. Decide: ask AAudio for 48 kHz only then, so it
  resamples at the likely cost of the fast path (`PLATFORM_AUDIO.md` §2), or say the tuner is unavailable.
- **One analysis thread for the session's life.** Each open builds a fresh ring and `Analyzer`, passed
  to it by `mpsc`; an abandoned consumer drops its analyzer. It polls with `recv_timeout` at about a
  quarter of a burst, because the callback may wake nothing (`AGENTS.md` §6).
- **An `epoch` rises with every open,** since `rebuilds` counts only disconnects. A consumer must not
  compare `end` or phase across epochs.
- **Later settings** go through a triple buffer: `Command`s reach only `Processor`.
- **`session` may depend only on `engine` and `audio_io`** (`tools/check-deps.sh`), so reading types
  are re-exported through `engine`.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [ ] Virtual-time tests in `session`: a reopen at 44.1 kHz rebuilds the analyzer at that rate; an
      output-only stream has none; a stop then a start raises `epoch`; no reading follows a stop.
- [ ] An input underrun in a held note never moves the needle off it, tested offline.
- [ ] Zero dropped blocks over a minute of listening on the Redmi, and the thread's CPU there, recorded.
- [ ] The cold snapshot's 33 ms cadence is unchanged. Readings publish every 16.7 ms while the input
      is live, and skip when `end` has not moved.
- [ ] `adr/0022`'s replay test covers the analyzer's settings.
- [ ] An ADR records the cadence, the thread's life and the unsupported rate. `ARCHITECTURE.md` §4 says who owns the analysis thread.

## Out of scope

The FFI and Dart (`T-030`). Low-power mode's 20 Hz (L9, M3).

## Implementation notes

**Plan approved by the owner, 2026-12-24,** with `T-030` in the same PR. Owner's decision on the open rate question: ask AAudio for
48 kHz, only on a phone whose native rate the tuner cannot analyse.

- **The underrun criterion is met by skipping the padding, not by a gap** (deviation from Context). A short AAudio read loses nothing:
  the late samples come first in the next read. Only the zeros `read_input` inserts are wrong.
- **The wait is not a quarter of a burst** (deviation): 5 ms on the Redmi would break Mid's 110 ms row. It rests three quarters of a
  burst after taking blocks, then looks every 1 ms.
- **The analyzer runs the lock,** against `dsp::note::nearest`, because Dart sees 60 of the 400 frames a second.
- Commits: underruns → lock and settings → thread, `epoch`, cadence → 48 kHz request → Dart stream (`T-030`) → docs.

## Verification performed
