---
id: T-031
title: A real note on the Redmi: the listening policy, and text
status: in-progress
milestone: M3
owner: claude
created: 2026-11-01
---

**Next part:** five minutes with a guitar, a tuner the owner trusts and a quiet room: the cents of each open string against it, and the
time from the pluck to the first needle, which a hum hid (`T-039`). The dev flavour logs both (`StageLog`). No code is expected.

## Goal

The moment the project has been building towards: play a string, and the right note and cents appear
on the phone, with no tap after the first run. Text is deliberate. This proves the path and measures
it; the strobe follows (`T-032`).

## Context

Read: `docs/adr/0036`, `docs/PRODUCT_SPEC.md` §2, `docs/PLATFORM_AUDIO.md` §5,
`packages/feature_tuner/lib/src/{listening_policy,tuner_controller,tuner_screen}.dart`,
`apps/diapason/patrol_test/lifecycle_test.dart`. Needs `T-003d`, `T-030` and the Redmi.

- `engineTarget` does not change. `listenWanted` starts from a stored consent, and a pause holds for
  the run (`adr/0036`). Consent storage goes through a `core_platform` interface.
- **Riverpod carries discrete state only** (the note, locked or not). Cents go through a
  `ValueListenable` (`ARCHITECTURE.md` §5). No `setState` in feature code.
- **Stage stamps:** log each stage's stream position and host time, dev flavour only, so the budget in
  `AUDIO_ENGINE.md` §1 can be read off a real run. Nothing here may reach the network or the prod build.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [x] The first run explains and asks; later launches listen with no tap; a pause holds across
      backgrounding in one run; a new launch listens; a denial never re-prompts. Tested on the policy.
- [x] L11 reruns on the Redmi with its patrol test updated, and `PLATFORM_AUDIO.md` §5 cites the run.
      L1, L2 and L8 are rerun, as their start conditions moved.
- [ ] On the Redmi: each open string of a guitar shows the right note, with cents against a reference
      tuner or tone. Recorded in the journal with the device, the OS and the date. **The notes are done, six of six. The cents were not
      compared with a tuner yet.**
- [ ] **End-to-end latency per stage**, measured against the rows of §1 (≤ 85, 110, 190 ms), and recorded. **Done from the
      callback to the screen.** The chain line needs a quiet room, and the input's own latency is `T-002f`'s.
- [x] **Mid already misses its target by 0.3 ms** (0.7 at 44.1 kHz) once the bridge counts (`adr/0042`): post readings from the
      analysis thread, which shortens the snapshot line, and add the bridge's line to `dsp::range::Ledger` and §1's table. If a row
      still misses, bring the owner the measured numbers. **Budgets do not move without the owner.**
- [x] The dev-only readout `SessionPanel` keeps working in dev and stg.

Added 2026-12-24 with the plan the owner approved, before any code. Listening by itself and storing a first setting create them:

- [x] Nothing the app stores is backed up, to the cloud or to another phone, and `check-android-release` fails a build where it would be.
- [x] The screen stays on while the tuner listens, until 60 s pass without a note (`PLATFORM_AUDIO.md` §6). Counted on the stream
      clock, and released on every way out.
- [x] A production build shows no build strings or stream internals. Microphone faults and their retry stay.
- [x] Living docs name no audio backend, engine state or gesture the code does not have, and `docs-check` scans `README.md`.

## Out of scope

The strobe, tokens and final layout (`T-032`, `T-033`). Temperaments and presets.

## Implementation notes

Decisions: `adr/0043` (readings posted by the analysis thread) and `adr/0044` (settings stay on the phone).

- **Two tuner pages can be alive during a transition, sharing one controller.** A single visible flag left the tuner deaf when the user
  came back quickly. The L11 device test found it, once returning was meant to listen. `setVisible` takes the page now.
- **`TunerSignal` holds plain subscriptions.** Riverpod pauses watchers under a covering screen, and that is when the lit screen has to go.
- **The consent is stored on the tap,** so a later launch can tell a refusal from a permission nobody asked for.
- **Deviation:** the keep-awake minute counts from the last *note*, so a hum keeps the screen on (`T-039`).
- **`check-android-release` judged a stale artifact,** the first `find` listed. It takes the newest now.
- The strings on screen are English literals, as before. Localisation is M6.

## Verification performed

2026-12-24, Redmi 23117RA68G, Android 16 (HyperOS).

- **Six open strings, played high to low:** E4 −2.8, B3 −2.7, G3 +1.8, D3 +0.5, A2 −0.3 and E2 −6.2 cents, medians over 1.6 to 2.9 s.
  Every note and octave right.
- **Stages:** `AUDIO_ENGINE.md` §1.
- **`just test-integration-android`:** 5 of 5: the contract with the microphone allowed and denied, L1 and L2 twice, and L11 with the
  pause and a new launch. **L8** by hand over adb: no capture client 1 s after the lock, and listening again after it with no tap.
- **`just test-android-device`,** debug and `--release`: a minute with 0 blocks dropped, 70 readings a second, and the phone hears its
  own A4 5 times out of 5.
- **The lock on the phone's own A4, against `main`:** three alternating runs of 10 s gave 77, 96 and 78 % of readings locked on `main`, and 57,
  93 and 40 % here. The owner puts it down to noise in the room. The lock is decided before anything this task changed.
- **Pause and keep-awake:** the window's flag is there while listening and gone once paused.
- **Release bundle:** 49 MB, 16 KB-aligned, no backup. The backup check fails on a planted `allowBackup` and on emptied rules.
