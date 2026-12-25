---
id: T-031
title: A real note on the Redmi: the listening policy, and text
status: in-progress
milestone: M3
owner: claude
created: 2026-11-01
---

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
- [ ] The first run explains and asks; later launches listen with no tap; a pause holds across
      backgrounding in one run; a new launch listens; a denial never re-prompts. Tested on the policy.
- [ ] L11 reruns on the Redmi with its patrol test updated, and `PLATFORM_AUDIO.md` §5 cites the run.
      L1, L2 and L8 are rerun, as their start conditions moved.
- [ ] On the Redmi: each open string of a guitar shows the right note, with cents against a reference
      tuner or tone. Recorded in the journal with the device, the OS and the date.
- [ ] **End-to-end latency per stage**, measured against the rows of §1 (≤ 85, 110, 190 ms), and recorded.
- [ ] **Mid already misses its target by 0.3 ms** (0.7 at 44.1 kHz) once the bridge counts (`adr/0042`): post readings from the
      analysis thread, which shortens the snapshot line, and add the bridge's line to `dsp::range::Ledger` and §1's table. If a row
      still misses, bring the owner the measured numbers. **Budgets do not move without the owner.**
- [ ] The dev-only readout `SessionPanel` keeps working in dev and stg.

Added 2026-12-24 with the plan the owner approved, before any code. Listening by itself and storing a first setting create them:

- [ ] Nothing the app stores is backed up, to the cloud or to another phone, and `check-android-release` fails a build where it would be.
- [ ] The screen stays on while the tuner listens, until 60 s pass without a note (`PLATFORM_AUDIO.md` §6). Counted on the stream
      clock, and released on every way out.
- [ ] A production build shows no build strings or stream internals. Microphone faults and their retry stay.
- [ ] Living docs name no audio backend, engine state or gesture the code does not have, and `docs-check` scans `README.md`.

## Out of scope

The strobe, tokens and final layout (`T-032`, `T-033`). Temperaments and presets.

## Implementation notes

## Verification performed
