---
id: T-033a
title: A string that becomes the strobe, on the real tuner screen
status: in-progress
milestone: M3
owner: claude
created: 2026-12-25
---

**Next part:** on the Redmi, charged and not in use: CPU listening, at rest and paused, frame times with a note, and the lifecycle rows. Then the
owner plays it.

## Goal

Replace the tuner's text scaffold with the screen the product is about: the two-band sweep of `T-033`, and a listening state worth
looking at. While nobody plays, the screen holds one string. A note bends that same string into the sweep, so nothing appears or
disappears. Built together with `T-032`, by the owner's decision of 2026-12-25: they judge the stall once, on this screen, before the merge.

## Context

Read: `T-032` (the law and the clock), `T-033` (the brief and its trade-dress limits), `docs/DESIGN_SYSTEM.md`, `docs/PRODUCT_SPEC.md` §2
and §4, `docs/ARCHITECTURE.md` §5.

- **Why a string:** the sweep's leftmost point has a vertical tangent, so a vertical string coils into it by changing only its curvature.
  A plucked string swings in loops between nodes, and those loops become the segments.
- **Information never waits for motion:** the note and its cents show in the frame that has them, whatever the string is doing.
- **Found on the way** (2026-12-25), in what the screen already showed: the note's name can flicker near 50 ¢, and "Flat" against "In
  tune" at ±3 ¢, as neither has hysteresis; an attack's blank frames (`AUDIO_ENGINE.md` §1) flash "–"; a screen reader is told nothing;
  the dev panel redraws the tuner 30 times a second.

## Acceptance criteria

- [ ] `just verify` passes; all six CI jobs green.
- [x] Tokens and two bundled faces in `core_ui`, their OFL texts in the licence page. A test holds `DESIGN_SYSTEM.md`'s token and motion
      tables to the code, and `check-deps` rejects a raw colour or a font name outside `core_ui`.
- [x] The string: still when paused, trembling with the microphone's level, coiling on a note, interruptible, uncoiling some seconds after
      the last one. With nothing to show and nothing moving, no frame is drawn.
- [x] Every state of `PRODUCT_SPEC.md` §2 but `too loud` and `too quiet` renders and has a widget test (those two are `T-033b`'s; `too quiet`
      was added on 2026-12-25: the RMS alone cannot tell a string too soft from a room).
- [x] The note, its intonation and an attack's blanks do not flicker: each has a test that failed before.
- [x] Goldens at 3 widths × 2 themes; contrast and tap-target guidelines; usable at 320 dp, in landscape and at the largest text.
- [x] A live region says the note and where it is, throttled. With reduced motion the screen is fully readable and nothing sweeps.
- [ ] On the Redmi, profile build: frame times, and CPU listening, at rest and paused, beside `T-041`'s table.
- [ ] The owner has played it: the stall, ±1 ¢, and the coil after ten plucks.

## Out of scope

`T-033b` and `T-033c`. Haptics (no setting yet), navigation between tabs, presets, Spanish (M6).

## Implementation notes

Decisions: `adr/0047` (the string, the law, the clock, the shader) and `adr/0048` (goldens).

- **One family, not three faces:** `Instrument Sans` has tabular figures, so no mono cut is needed. No face considered has ♯: `NoteGlyph` draws it.
- **A package's assets sit under `lib/` and are named by their `packages/` key.** Under the plain key the shader was not found in the
  package's own tests.
- **Text looks heavier light-on-dark than dark-on-light in the goldens.** It is the renderer's contrast, not a wrong weight: the images are
  the same byte for byte in any order.
- **A listening string never holds still,** so `pumpAndSettle` never returns while the tuner listens: `settle` in the tests.
- `check-deps` rejected `dart:io` in `core_ui`'s tests as well as its widgets. `AGENTS.md` §5 speaks of widgets, and a test now reads a doc.

## Verification performed

2026-12-25, Fedora 45. On the code as it was, the three new tests of what flickered fail: the note near 50 ¢, the intonation at 3 ¢, an attack's
blanks. The images CI drew are the ones this machine draws, byte for byte. The screen holds contrast, 48 dp targets and its own space from 320 × 568 at 200 % text to 1024 × 768, in both shapes.

**On the Redmi,** profile build, dev flavour, 2026-12-25, one line of 600 frames from launch, listening: 120 frames a second, median / 99th
percentile / worst: build 0.6 / 1.9 / 10.5 ms, raster 2.4 / 6.1 / 19.3 ms. CPU is still to be measured: the phone was in a call.
