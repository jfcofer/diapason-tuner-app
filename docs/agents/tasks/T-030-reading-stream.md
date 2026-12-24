---
id: T-030
title: Stream readings to Dart, and keep the fake engine honest
status: blocked
milestone: M3
owner: claude
created: 2026-11-01
---

**Blocked on the Redmi with a person at it** (since 2026-12-24): two of the runs left install an app, and HyperOS wants a tap
for each.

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
- [ ] `just test-integration-android` runs the contract on the Redmi, with a device-only `hearsTone`
      (speaker to microphone) if it proves stable, and a recorded reason if it does not.
- [ ] Profile-build cost of the stream on the Redmi, recorded: what one reading costs Dart per second.
- [ ] A new ADR records the hot stream and adds the ledger's missing rows (ring wait,
      thread wake, frb, Flutter). It refines `adr/0028` by superseding the part it changes.

## Out of scope

Note math and anything on screen (`T-031`). The strobe (`T-032`).

## Implementation notes

Decisions: `adr/0042`. The contract takes a `play` callback, because the fake hears nothing by itself. What is left:

1. **`just test-integration-android`,** phone unlocked and media volume at about half. The contract's three new rules and the
   self-hearing check in `engine_roundtrip_test.dart` have never run in the app. Tried on 2026-12-24: the APK builds, and the
   install was refused.
2. **The bridge's cost, in a profile build.** Run the app with a listener on `readings` for 8 s and without one for 8 s, a few times
   over, and compare `/proc/self/task/*/schedstat` per thread, which Dart can read. For the delay, let the DTO carry the wall
   clock when it is sent. Neither belongs in the shipped code. Then add the bridge's line to the ledger (`dsp::range::Ledger`,
   `AUDIO_ENGINE.md` §1), and tick the ADR criterion.

3. **`just test-android-device`,** which installs nothing: the first run of `android_listen` in debug, where the allocation trap
   covers the tuner's callback, and of the script with it in.

`hearsTone` proved stable without the app (15 of 15, `T-029`), so the device test requires it.

## Verification performed

- `just gen` leaves no drift. The fake passes the contract with the microphone granted and refused. Each new rule has a fake that
  breaks it and is caught: readings without the microphone, readings after a stop, none at all, and a clock that stands still.
