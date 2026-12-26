---
id: T-041
title: Nothing runs when nothing is heard
status: todo
milestone: M4
owner: unassigned
created: 2026-12-25
---

## Goal

A tuner left paused, or an app on another screen, should cost nothing. Today the session thread wakes 30 times a second for the
app's whole life, and sends Dart a snapshot each time, with no stream open. `PLATFORM_AUDIO.md` §6 also promises savings that no task
owned. Settle both before the metronome (M4) builds on the same thread.

## Context

Read: `docs/adr/0022`, `docs/ARCHITECTURE.md` §4, `docs/PLATFORM_AUDIO.md` §6, `rust/crates/session/src/driver.rs` (`run`), and
`packages/audio_engine/lib/src/testing/engine_contract.dart`. It changes the `EngineHandle` contract ("about 30 times a second,
whether or not a stream is open"), so the owner approves its plan first.

- **What leans on the repeats:** `verifyEngineContract` and the patrol test for L1 count snapshots while stopped, to prove that nothing
  else comes. `TunerSignal` counts them to notice a stalled microphone, but only while one is open.
- **A lead, not a decision:** while stopped, publish what changed, then sleep until the next request.
- **Not measured yet.** Android freezes most cached apps soon after they leave the screen, so the cost may be mostly the paused tuner's.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [ ] The session's CPU and wake-ups on the Redmi, before and after: listening, paused, and in the background.
- [ ] With no stream open, neither the session thread nor Dart runs until something is asked, or the figures say why it does not matter.
- [ ] `verifyEngineContract` still proves that no reading follows a stop, on the fake and on the phone.
- [ ] `PLATFORM_AUDIO.md` §6: the stop after 60 s of silence is built, or dropped with its reason. The rest names its task.

## Out of scope

The 20 Hz low-power mode (L9, M3) and the strobe under thermal pressure (`T-033`).

## Implementation notes

## Verification performed
