---
id: T-029
title: Give the analyzer a thread, and rebuild it with every stream
status: done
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

- [x] `just verify` passes; all six CI jobs green.
- [x] Virtual-time tests in `session`: a reopen at 44.1 kHz rebuilds the analyzer at that rate; an
      output-only stream has none; a stop then a start raises `epoch`; no reading follows a stop.
- [x] An input underrun in a held note never moves the needle off it, tested offline.
- [x] Zero dropped blocks over a minute of listening on the Redmi, and the thread's CPU there, recorded.
- [x] The cold snapshot's 33 ms cadence is unchanged. Readings publish every 16.7 ms while the input
      is live, and skip when `end` has not moved.
- [x] `adr/0022`'s replay test covers the analyzer's settings.
- [x] An ADR records the cadence, the thread's life and the unsupported rate. `ARCHITECTURE.md` §4 says who owns the analysis thread.

## Out of scope

The FFI and Dart (`T-030`). Low-power mode's 20 Hz (L9, M3).

## Implementation notes

**Plan approved by the owner, 2026-12-24,** with `T-030` in the same PR. Owner's decision on the open rate question: ask AAudio for
48 kHz, only on a phone whose native rate the tuner cannot analyse.

- **The underrun criterion is met by skipping the padding, not by a gap** (deviation from Context). A short AAudio read loses nothing:
  the late samples come first in the next read. Only the zeros `read_input` inserts are wrong.
- **The thread looks every 1 ms, always** (deviation: the task said a quarter of a burst, 5 ms on the Redmi, over Mid's budget).
  Resting for most of a burst was built and measured first. It fails on the Redmi, whose callbacks are not regular (`adr/0041`).
- **The analyzer runs the lock,** against `dsp::note::nearest`, because Dart sees 60 of the 400 frames a second.
- `TunerSettings` have no Dart setter: nothing in the app sets them until M3's settings exist.

Decisions: `adr/0041`. The Dart half is `T-030`, in the same PR.

## Verification performed

- **Host:** each criterion has a test on virtual time, in `session/src/supervisor/tests.rs`, `session/src/driver.rs` and
  `engine/tests/tuner.rs`. With the fix taken out, the late-microphone test fails. The thread's tests ran 12 times without a
  failure.
- **Redmi 23117RA68G, Android 16, 2026-12-24, no install needed:** `android_conformance` green, a resampled 44.1 kHz stream
  included, and the allocation trap armed. `android_listen`, run by itself in release: 60 s, 57.2 readings a second, **0 blocks dropped**, 5 late
  blocks at start-up, worst callback 751 µs. **Not run:** its debug build,
  where the trap covers the tuner's callback on the device (the host's no-allocation test does cover it), and the three together
  from the script. `T-030` has both.
- **CPU there:** the analysis thread 8.9 % of a core in a quiet room and 28 to 31 % while an A4 rings, as reported. Sampled, the
  core was at 500 of 2000 MHz two times in three: about 11 % at full speed. The session thread takes 1.3 %.
- **It hears itself:** the phone's own A4 locked 15 times out of 15, at 440.00 ± 0.02 Hz, 0.5 s after it started (once 1.0 s).
