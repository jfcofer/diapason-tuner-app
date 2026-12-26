---
id: T-040
title: Work with the phone from across the room
status: in-progress
milestone: M3
owner: claude
created: 2026-12-25
---

## Goal

The phone's cable is too short to play an instrument next to, so what is left to try on it (`T-031`, `T-032`, `T-039`) happens over
Wi-Fi. That has to work with every device recipe, and with no laptop in reach. Clear the drift found on the way.

## Context

Read: `docs/DEVELOPMENT.md` §3 and §6, `tools/README.md`, `tools/session-start.sh`. Plan approved by the owner, 2026-12-25.

- adb calls one phone on a cable *and* on Wi-Fi "more than one device". Six scripts and `just run` each looked for the device on
  their own, and all but one reported that as no device at all.
- The dev flavour's notes (`StageLog`) go to the phone's log, whose buffer is 256 KiB: a day later they were gone.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [x] One place picks the device. Its rules are proven in `just verify` and CI on a stub `adb`: one phone twice, two phones, none,
      unauthorised, offline, `ANDROID_SERIAL`.
- [ ] On the Redmi with no cable: `just phone`, `just mic-clients`, `just test-android-device`, `just test-integration-android` and
      `just run` work, and `just phone notes` goes on after the connection drops.
- [x] `DEVELOPMENT.md` says how to set it up, once.
- [x] `docs-check` reads the agent files, and fails on a fake that does not exist.

## Out of scope

`T-041`, found on the way. Latency figures: Wi-Fi carries commands and logs, never audio.

## Implementation notes

- **The cable wins** when a phone is attached twice: it is faster and does not drop.
- **Drift cleared:** an agent file named a `FakeEngine` that never existed, and nothing read those files; `ROADMAP.md` still had the
  spine proven on two platforms; `bootstrap.dart` replaced Flutter's error handler with the same one.
- **`bench-android.sh` records the transport and the power source,** since the baseline was taken on USB power.

## Verification performed
