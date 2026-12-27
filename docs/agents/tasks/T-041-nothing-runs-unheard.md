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
- [x] The session's CPU and wake-ups on the Redmi, before and after: listening, paused, and in the background.
- [x] With no stream open, neither the session thread nor Dart runs until something is asked, or the figures say why it does not matter.
- [x] `verifyEngineContract` still proves that no reading follows a stop, on the fake and on the phone.
- [x] `PLATFORM_AUDIO.md` §6: the stop after 60 s of silence is built, or dropped with its reason. The rest names its task.

## Out of scope

The 20 Hz low-power mode (L9, M3) and the strobe under thermal pressure (`T-033`).

## Implementation notes

Decision: `adr/0050`. Built on `T-043`'s branch, by the owner's decision of 2026-12-27.

- **Whether to sleep is one pure function,** `patience`, so that no test has to wait to see nothing happen.
- **The fake lost what was said while a listener joined:** it gave the latest and only then subscribed. Both engines now share `Latest`.
- **The first probe in the contract was not harmless.** `stopTone` forgot the tone that the contract keeps across a stop. Repeating the
  permission is what changes nothing.

## Verification performed

2026-12-27, on the Redmi, profile build, dev flavour, over 8 to 10 s each, share of one core and wakes a second:

| | Before | After |
|---|---|---|
| Paused, on screen | 4.5 %: session 1.1 % and 48, Dart 3.4 % and 50 | nothing; 0.2 % was Android's own profile saver |
| In the background, 3 to 4 s after leaving | 1.9 %: session 0.1 % and 7, Dart 1.6 % and 27 | 0.0 % |
| In the background, 22 s after | 0.0 %: Android had frozen it | not measured again |
| Listening, the gate closed | analysis 6 to 7 %, session 0.6 % | the same |

`just test-integration-android`: 5 of 5, the engine contract among them, with a stopped session asked for each snapshot.
