---
id: T-041
title: Nothing runs when nothing is heard
status: in-progress
milestone: M4
owner: claude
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
- **Measured on the Redmi** (2026-12-25, profile build, dev flavour, over 8 s each, share of one core as `/proc` counts it):

| | Session thread | Dart | Together |
|---|---|---|---|
| Paused, on screen | 1.4 %, 54 wakes/s | 5.0 %, 54 wakes/s | about 6 % |
| In the background, 2 s after leaving | 1.2 %, 53 wakes/s | 4.9 %, 53 wakes/s | about 6 % |
| In the background, 22 s after | 1.4 %, 54 wakes/s | 4.8 %, 54 wakes/s | about 6 %, and Android had not frozen it |

- **Listening,** the same build spends 40 % in Dart and 15 % in the raster thread, against 18 % in the analysis: the dev panel redraws at
  30 Hz. `T-032` measures the screen that ships.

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
