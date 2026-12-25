# 0042 — Readings reach Dart on a stream of their own, open only while somebody listens

**Status:** Accepted · 2026-12-24 · in part superseded by [0043](0043-post-readings-as-they-come.md)

## Context

The tuner publishes at 60 Hz (`adr/0028`). What crosses the bridge today is one session snapshot of 30 fields at 30 Hz, and
`SessionPanel` rebuilds on each. `adr/0028` spoke of "tuner snapshots" without saying what they are.

Neither side of the bridge drops anything. A Dart stream that nobody reads keeps every event, and the engine is subscribed to once
for the app's life.

## Decision

- **A `TunerReadingDto` of scalars on its own `StreamSink`.** The session snapshot keeps its fields and its 33 ms. This replaces
  `adr/0028`'s "tuner snapshots publish at 60 Hz": readings do, and snapshots do not.
- **The facade opens the bridge stream when the first listener comes and closes it when the last one goes.** Nobody listening costs
  nothing, and nothing piles up. A new listener starts with the next reading, not a replay.
- **`TunerReading` is a `core_domain` value with no Riverpod provider,** because continuous values bypass the widget tree
  (`adr/0004`). `T-031` puts what is discrete, the note and the lock, into state.
- **The reading carries the clock pair,** the newest block's frame and when it is heard. It is the speaker's time, so for the
  microphone only the rate between two pairs means anything.
- **`verifyEngineContract` holds both engines to it:** no reading without the microphone, none after a stop, `end` rising within an
  epoch and `epoch` never falling. The fake hears only what a test plays it (`emitReading`).

## Consequences

- The ledger has the ring wait and the thread's wake as one line, the look (`adr/0041`), and Flutter's as the display frame.
- **The bridge takes 0.4 to 0.8 ms** on the Redmi, by the medians of five 8 s runs in a profile build. One reading in a hundred waits
  3 to 7 ms, while Dart builds a frame it would have missed anyway. With 0.8 ms Mid's worst case is 110.3 ms, 110.7 at 44.1 kHz,
  over its 110 ms target. The owner keeps the target (2026-12-24): the line joins the ledger in `T-031`, together with the remedy,
  posting from the analysis thread.
- **Listening costs** 1 to 3 % of a core on Dart's thread and 0.5 to 0.8 % on the session's, as the phone reports it at 55 readings a
  second. That is on top of the 10 to 17 % the 30 Hz dev panel already takes there.
- The Redmi gives 55 to 57 readings a second, not 60. Its callbacks come up to 22 ms apart, and a period with nothing new sends
  nothing.
- Nothing in the shipped app listens until `T-031`.

## Options rejected

- **The reading inside the snapshot at 60 Hz:** 30 fields and two strings for every reading, and a panel that rebuilds twice as
  often.
- **A bridge stream open for the app's life,** as the snapshot's is: 60 readings a second would queue up whenever no screen reads
  them.
- **Polling from Dart with a synchronous call on each frame:** it would put the UI's clock in charge of what the
  engine's 16.7 ms already decides.
- **Dropping the engine's silent readings:** a needle could not tell silence from a stalled engine.
