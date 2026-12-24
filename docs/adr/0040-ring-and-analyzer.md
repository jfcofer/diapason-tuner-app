# 0040 — The callback's front end crosses a ring of small blocks to a thread-less analyzer

**Status:** Accepted · 2026-12-24 · in part superseded by [0041](0041-analysis-thread.md)

## Context

`dsp::chain` was split at a ring buffer (`adr/0028`), but the ring did not exist and nothing outside `dsp`'s tests called
the chain. `T-027` and `T-028` build the path up to a reading. What had to be settled:

- **`Front::new` allocates,** and the callback learns the rate the device granted only while it runs.
- **Full blocks cost latency.** Waiting to fill 256 samples would hold a short burst for up to 5.3 ms, and Mid's ledger
  has 1.5 ms to spare (`AUDIO_ENGINE.md` §1).
- **A thread cannot live in `engine`.** Its `clippy.toml` bans `thread::sleep` and `Instant::now` crate-wide, because the
  crate is the real-time path. Comments in `dsp` said that `engine` would own the threads.

## Decision

- **`Engine::prepare_tuner` adds a tuner to an engine;** `Engine::prepare` stays as it was. Only the first makes the
  callback run `Front`, so the tone and the metronome never pay for the tuner. `session` keeps the second until `T-029`
  gives the analyzer a thread: a ring nobody drains would only fill and count drops.
- **The ring is `rtrb`, 128 blocks of at most 256 samples** (about 130 KB). Each carries its stream frame, its rate and the
  gate's state after it. A callback always pushes at least one block, however short, so capacity in time depends on the
  burst: 256 ms at 96 frames, 640 ms at the Redmi's 960.
- **A full ring drops the newest block and counts it** (`EngineSnapshot::blocks_dropped`). `Front` still runs on it, so the
  gate and the DC block stay with the stream.
- **One `Front` per supported rate is built up front.** At any other rate, or without an input, nothing is pushed and
  `EngineSnapshot::analysing` is false.
- **`Analyzer` is sans-IO,** like `session`'s `Supervisor` (`adr/0022`): `pump()` takes what is in the ring and returns.
  **The thread that calls it will be `session`'s** (`T-029`).
- **A gap makes the chain start again.** The sound on either side of it does not join, and a window over both reads a
  period neither has. `Analysis` is fed 110 ms of silence with the gate closed, which clears every window and the octave
  guard without allocating. Time still comes from the stream: a frame's end is its block's frame plus its offset within it.
- **A `Reading` goes out, and `unpitched` comes back, by a `triple_buffer` each.** Both are levels, so the latest wins.
- **A reading carries two running integrals, `cycles` with the `samples` they cover,** one over the estimate and one over the
  needle. The samples are part of it because a frame without a pitch adds to neither. A phase error is then
  `Δcycles − f_target · Δsamples / rate`, and a dropped frame is not read as a jump.
- **`engine` denies the panicking constructs** outside tests, as `adr/0021` asks of what runs in a release build.

## Consequences

- The whole path runs offline in tests: a recording reads exactly as `Analysis` alone reads it.
- After an overflow a held note comes back as any onset does: the right letter first, and within 5 ¢ once §1's ledger has
  passed. Measured, a 110 Hz tone resuming mid-wave starts 42 ¢ sharp.
- **An input underrun is not seen as a gap.** `audio_io` pads a short read with zeros and the frames go on, so the chain reads
  across it: 2 ms of zeros in a held note bends the needle by up to 130 ¢ for 15 to 30 ms. `T-029` has to close this before
  anything on screen depends on a reading.
- `T-029` must give the thread a bound on how late it may be: 128 ms if a device ever moves 48 frames at a time.
- The phase integrals only mean something as differences within one stream. `T-029`'s `epoch` marks where that ends.

## Options rejected

- **Collecting full blocks in the callback:** up to 5.3 ms, more than Mid's headroom.
- **A ring of samples beside a ring of headers:** two rings to keep in step, and slices that wrap at the consumer.
- **`T-027`'s 47 blocks:** 250 ms only if every block is full. At a 96-frame burst they are 94 ms.
- **Dropping the oldest block:** the producer cannot take from an SPSC ring, and a lock is not allowed (`AGENTS.md` §6).
- **Rebuilding `Analysis` at a gap:** it plans six FFTs, on a thread that is late already.
- **Padding a gap with its own length of silence:** a short gap would leave the old note in the window, and a long one costs
  time in proportion to how late the thread already is.
- **Integrating the phase in Dart:** 60 snapshots a second see 60 of the 400 frames.
