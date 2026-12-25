---
id: T-030
title: Stream readings to Dart, and keep the fake engine honest
status: done
milestone: M3
owner: claude
created: 2026-11-01
---

## Goal

Readings reach Dart at 60 Hz on their own stream, without pushing the 28-field session DTO to that
rate, and the contract binding the fake and real engines covers them.

## Context

Read: `docs/adr/0003`, `docs/adr/0021`, `docs/adr/0028`, `docs/ARCHITECTURE.md` §5,
`packages/audio_engine/rust/src/api/`, `packages/audio_engine/lib/src/{engine_facade,fake_engine}.dart`,
`packages/audio_engine/lib/src/testing/engine_contract.dart`, `core_domain`'s `SessionSnapshot`.

- **A scalar-only `TunerReadingDto` on its own StreamSink.** `SessionPanel` must never rebuild at 60 Hz.
- **frb's cost at 60 Hz is unmeasured.** Measure it in a profile build; do not assume it.
- **The DTO today drops `clock`.** Readings carry the clock pair: `host_time_ns` is speaker
  presentation, not capture, so a consumer uses only its slope (`T-032`).
- Regenerate with `just gen`; frb bindings are never hand-edited (`AGENTS.md` §8).
- The FFI `api` module's panic denials bind this code (`adr/0021`).

## Acceptance criteria

- [x] `just verify` passes; all six CI jobs green; `check-drift` clean after `just gen`.
- [x] `verifyEngineContract` adds, for both engines: no reading without the microphone, none after
      stop, and `end` rising within an epoch. The fake gains `emitReading`.
- [x] `just test-integration-android` runs the contract on the Redmi, with a device-only `hearsTone`
      (speaker to microphone) if it proves stable, and a recorded reason if it does not.
- [x] Profile-build cost of the stream on the Redmi, recorded: what one reading costs Dart per second.
- [x] A new ADR records the hot stream and adds the ledger's missing rows (ring wait,
      thread wake, frb, Flutter). It refines `adr/0028` by superseding the part it changes. **Deviation:** frb's line is in
      `AUDIO_ENGINE.md` §1 as text. In the table it breaks Mid's target, and the owner chose to add it with the remedy (`T-031`).

## Out of scope

Note math and anything on screen (`T-031`). The strobe (`T-032`).

## Implementation notes

Decisions: `adr/0042`. The contract takes a `play` callback, because the fake hears nothing by itself. `hearsTone` proved stable
without the app (20 of 20 across `T-029`'s runs and these), so the device test requires it.

**How the bridge was measured,** for whoever repeats it: a throwaway patch, not in the tree. The DTO carried the wall clock when it was
sent, and Dart compared it with its own on arrival. Dart also read `/proc/self/task/*/schedstat` around 8 s phases with a listener on
`readings` and without one, in turn. Read the log as it streams: the buffer dropped half of the first run.

## Verification performed

- **Host:** `just gen` leaves no drift. The fake passes the contract with the microphone granted and refused. Each new rule has a fake
  that breaks it and is caught: readings without the microphone, readings after a stop, none at all, and a clock that stands still.
- **Redmi 23117RA68G, Android 16, 2026-12-24:** `just test-integration-android`, 5 of 5. The real engine keeps the contract with the
  microphone allowed and denied, and the app heard its own A4: needle 440.04 Hz, locked. `L1`, `L2` and `L11` still pass.
- **`just test-android-device`** in debug: all three parts, with the allocation trap over the tuner's callback. 60 s, 0 blocks dropped.
- **The bridge,** in a profile build: numbers in `adr/0042`.
