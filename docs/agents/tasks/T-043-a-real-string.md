---
id: T-043
title: The string moves like a string, and its light is where it should be
status: in-progress
milestone: M3
owner: claude
created: 2026-12-27
---

## Goal

The owner asked for the best motion the app can have, the listening state included. A look for what stands in the way found faults
nobody had recorded: the light that runs along the string lights everything behind it, a string shakes for somebody who asked for no
motion, and in a quiet room listening looks like a stopped app. Repair them, and let a struck string move as a struck string does.

## Context

Read: `docs/DESIGN_SYSTEM.md` §3, `docs/adr/0047`, `packages/core_ui/lib/src/strobe_motion.dart` and `packages/core_ui/lib/shaders/strobe.frag`.
Built together with `T-041`, on one branch, by the owner's decision of 2026-12-27.

- **The light:** the shader squared a distance with `pow`, which GLSL leaves undefined for a negative base. In the committed golden
  `tuner_phone_dark.png` the string is (193, 155, 38) all the way down below the glint, where it should fall back to (145, 117, 35), and
  behind a lock's wave the whole sweep is solid. **The Redmi's Mali draws it right** (seen 2026-12-27): the fault is in the renderer that
  draws the goldens, and on any other GPU that takes the same liberty. So the goldens certified a picture that the phone does not show.
- **Reduced motion:** `StrobeMotion.look` sets the swing whatever `reduced` says. The test covered only the one way that does not.
- **The owner's choice** (2026-12-27): the motion of a real pluck, and in a quiet room a sway so slow and faint that it cannot be taken for sound.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [ ] The light of a glint and of a lock's wave falls off on both sides, by a test on the pixels that failed before. No shader calls `pow`.
- [ ] With reduced motion nothing swings: struck, arriving or let go. Each has a test that failed before.
- [ ] A pluck starts without a jump, runs along the string, and its higher modes die first, the same at 60, 90 and 120 Hz.
- [ ] In silence a listening string sways, slowly and by less than 2 dp. In no other look, and never with reduced motion.
- [ ] Goldens hold a struck string and a lock's wave half-way.
- [ ] On the Redmi, profile build: frame times and CPU no worse than before, at least 60 fps.
- [ ] `docs-check` fails on a doc that names a backend the code does not have, and `PLATFORM_AUDIO.md` §1 passes it.
- [ ] The owner has seen it on the phone.

## Out of scope

Haptics (no setting yet, M6). The strobe's law and clock (`adr/0047`). `T-033b`'s states.

## Implementation notes

## Verification performed
