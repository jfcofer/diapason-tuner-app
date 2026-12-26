---
id: T-033a
title: A string that becomes the strobe, on the real tuner screen
status: in-progress
milestone: M3
owner: claude
created: 2026-12-25
---

**Next part:** the lifecycle rows again on the second version (they reinstall the app, so after the owner has played it). The owner plays it: does *in tune* now come and stay, is
the note the right size, and does the listening string please?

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
- [x] On the Redmi, profile build: frame times, and CPU listening, at rest and paused, beside `T-041`'s table.
- [ ] The owner has played it: the stall, ±1 ¢, and the coil after ten plucks.

## Out of scope

`T-033b` and `T-033c`. Haptics (no setting yet), navigation between tabs, presets, Spanish (M6).

## Implementation notes

**After the owner first played it (2026-12-26)** they found that *in tune* hardly ever came, that the sweep was not the asymmetric one of `T-033`, and that the
note was too large. All three were so:

- **The lock was at fault, not the player:** `adr/0049`. It is `dsp` work, whose plan the owner approved with the ±3 ¢ kept.
- **The sweep had been a cropped circle,** its centre at 65 % of the width. In the reference photos it is near 77 %, with a long run over the top and a short one below.
- **The strobe does not stop for a lock:** the owner's choice, against easing it to rest.
- **The state in words is in the middle of the height, and the button in the middle of the width** (the owner's suggestion, 2026-12-26). The words had borrowed the line under a
  note that was not there. A centred button would have had the string through its left end, so the string fades out above it.
- **The string stood at the edge** and read as a border. It now stands a third of the way in, and moves aside when nobody listens.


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

**On the Redmi,** profile build, dev flavour, 2026-12-25, its panel at 120 Hz, in a room with other sound in it, the battery at 11 %:

| | Session | Dart | Raster | Analysis | All of the app |
|---|---|---|---|---|---|
| Listening, with notes now and then, 10 s twice | 0.6 % | 19–22 % | 18–23 % | 13–21 % | 63–80 % |
| Paused | 0.7 % | 2.5 % | 0 | 0 | 3.1 % |

- **Against `T-041`'s table:** the text screen took 40 % in Dart and 15 % in the raster thread listening, and about 6 % paused.
- **Frames,** 600 to a line, median / 99th percentile / worst: build 0.6–1.5 / 1.9–4.0 / 4.3–10.5 ms, raster 2.4–3.2 / 5.7–7.3 / 6.8–10.4 ms. One
  frame at launch took 19.3 ms to raster.
- **From a reading's arrival to the screen:** 8.8–9.6 / 14.0–15.2 / 15.2–17.0 ms, on five notes (`T-031` had 10.1–11.7 / 17.2–20.4 / 18.4–21.4).
- **The phone's own A4:** read as A4 at 0.0 cents for 6.1 s. Over 1.8 s of it the strobe moved 0.07 of a period, 6 dp, while the needle came to
  −0.6 cents: what the law says of such an error, with the room's sound mixed in. Not a test of a dead stop: that needs a quiet room.
- **Lifecycle:** `just test-integration-android`, 5 of 5: L1, L2 and L11 on the new screen, and the engine contract.

**The second version on the Redmi,** 2026-12-25 at 23:06, the same room, profile build:
- **CPU** listening, with notes now and then: Dart 20.7 %, raster 27.5 %, analysis 14.0 %, all of the app 77.5 %. As the first version.
- **Frames:** build 1.0 / 2.5 / 4.0 ms, raster 3.1 / 5.3 / 7.2 ms.
- **The phone's own A4 locks and stays locked** in six captures in a row, one wave of light in the first, and the strobe does not move between them. The first version never
  locked on it in that room.
