---
id: T-033b
title: The tuner's other states: too loud, a route change, low power, and the tick on lock
status: todo
milestone: M3
owner: unassigned
created: 2027-01-01
---

## Goal

The string, the strobe and the note are on the screen (`T-033a`). What `PRODUCT_SPEC.md` §2 and `PLATFORM_AUDIO.md` still ask of the tuner is not: it says
nothing when it clips or when the sound comes from another microphone, and it does not slow down for a tired battery.

## Context

Read: `docs/PRODUCT_SPEC.md` §2 and §4, `docs/PLATFORM_AUDIO.md` §2 (device disconnect), §5 (L9) and §6, `docs/DESIGN_SYSTEM.md` §3, `docs/ARCHITECTURE.md` §4. A
slice of `T-033`. It touches the engine and the FFI surface, so its plan needs the owner's approval first.

- **`too loud`** needs a peak. `EngineSnapshot` carries an RMS only, which cannot tell a loud string from a clipped one. Computed in the callback: `AGENTS.md` §6.
- **`too quiet`:** the gate decides, and the screen cannot tell a soft string from a quiet room. Say what would tell, or record why it has no display.
- **The route change:** `SessionSnapshot.rebuilds` counts them already. Only the dev panel shows it.
- **The tick on lock** is optional, so it needs a setting, and no settings screen exists (M6). `core_platform` has no haptics yet.
- **Low power and heat:** 20 readings a second, and 30 fps for the strobe. Android says both; `core_platform` asks for neither.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [ ] Clipping shows `too loud` within a second and goes when it stops. A test drives it through `OfflineBackend`; the no-allocation test still passes.
- [ ] `too quiet` renders, or an ADR says why not and `PRODUCT_SPEC.md` agrees.
- [ ] A route change shows a brief indicator, and a screen reader says it.
- [ ] The lock gives one tick when the setting is on. The owner decides its default, and where it is until M6.
- [ ] Under low-power mode at most 20 readings a second reach Dart, and L9 in the lifecycle matrix has its proof.
- [ ] Goldens for each new state (`TESTING.md` §1).

## Out of scope

The settings screen. Haptics on the beat (M5).

## Implementation notes

## Verification performed
