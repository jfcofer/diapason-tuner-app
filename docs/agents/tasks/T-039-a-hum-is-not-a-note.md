---
id: T-039
title: A room that hums is not a note
status: todo
milestone: M3
owner: unassigned
created: 2026-12-24
---

## Goal

`PRODUCT_SPEC.md` §2 says that ambient noise raises the gate rather than producing wrong readings. A hum breaks that: it has a pitch,
so the tuner shows it as a note, for as long as it lasts, with nobody playing.

## Context

Read: `docs/AUDIO_ENGINE.md` §2 (the gate), `rust/crates/dsp/src/gate.rs`, `chain::Analysis::unpitched`, `docs/adr/0036`. It is `dsp` work,
so its plan needs the owner's approval first.

- **Seen on the Redmi, 2026-12-24** (`T-031`): about 64 Hz at −55 dBFS, shown as C2 at −29 to −46 cents and at times as B1. Something
  opened the gate at −50 dBFS, and its close threshold of −56 dBFS sits under the hum, so it never closed again.
- **Why:** the floor learns while the gate is closed, or open and *unpitched*. A pitched sound is never learned, or a held note would close
  the gate on the player.
- **It is not only the hum** (2026-12-25, a model of the gate over the owner's `silence` take, scaled). 10 ms blocks of a real room spread
  over 11 dB. The floor is the quietest of them, so the close threshold lands inside the room's own level, and any loud block restarts
  the hold. At −55 dBFS and above the gate never closes again, told it is unpitched or not. White noise, which the tests use, barely
  spreads. With the floor and the closing test on the mean power of 50 ms, it closes in 0.26 s.
- **The plan the owner approved on 2026-12-25:** that change, opening still on one 10 ms block. Single notes then leave the screen up to
  0.9 s sooner at the end of their decay, which the owner accepts. A *pitched* hum that starts under a note stays open.
- **What it costs since the tuner listens by itself:** the screen never sleeps, as a hum counts as a note (`PLATFORM_AUDIO.md` §6).
- **Leads, not decisions:** a string decays and a hum does not; a hum sits a few dB over the floor learned just before; a hum keeps its
  level over seconds. A bowed string and a held wind note do not decay either.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [ ] A recording of a real hum under `adr/0037`, and synthetic hums at 50, 60 and 64 Hz with harmonics, show no note after a few seconds,
      from a closed gate and after a string has opened it.
- [ ] A string plucked over the hum still reads within the latency rows of §1, and its decay is shown as long as it is today.
- [ ] A steady bowed or blown note of 30 s stays shown.
- [ ] Every figure of the recorded fixtures is unchanged, or the change is recorded.

## Out of scope

Removing the hum from the signal (a notch or a comb): it would eat the strings that share its partials.

## Implementation notes

## Verification performed
