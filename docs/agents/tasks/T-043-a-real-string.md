---
id: T-043
title: The string moves like a string, and its light is where it should be
status: done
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

- [x] `just verify` passes; all six CI jobs green.
- [x] The light of a glint and of a lock's wave falls off on both sides, by a test on the pixels that failed before. No shader calls `pow`.
- [x] With reduced motion nothing swings: struck, arriving or let go. Each has a test that failed before.
- [x] A pluck starts without a jump, runs along the string, and its higher modes die first, the same at 60, 90 and 120 Hz.
- [x] In silence a listening string sways, slowly and by less than 2 dp. In no other look, and never with reduced motion.
- [x] Goldens hold a struck string and a lock's wave half-way.
- [x] On the Redmi, profile build: frame times and CPU no worse than before, at least 60 fps.
- [x] `docs-check` fails on a doc that names a backend the code does not have, and `PLATFORM_AUDIO.md` §1 passes it.
- [x] The owner has seen it on the phone (2026-12-27): it all feels right, the sway, the stroke and the wave as they are.

## Out of scope

Haptics (no setting yet, M6). The strobe's law and clock (`adr/0047`). `T-033b`'s states.

## Implementation notes

- **Four modes, solved.** Each is a displacement and the same a quarter of its period on, turned and shrunk by the time that passed. The first
  goes round in 320 ms, half as fast as before, or the eye does not catch the bend on its way up.
- **A stroke sets the speed and does not add to it.** The first version added, and struck a string that was swinging the other way to a halt. A
  string that swings wider than a stroke would take it is left alone, or it would reach the note.
- **The veil had steps in its outline** where the third mode's `abs` turned, seen on the phone. It is now the root of the modes' squares, wider
  after a stroke, whose modes start together and add up in the bend.
- **The string rings for some 3.4 s before it lies still,** up from under 2: it dies away at a string's pace.
- **It is drawn in its own strip while straight.** The pictures are the same byte for byte. What it saves is the GPU's, whose load this phone does
  not let `adb` read, so no figure is claimed.
- **The golden sheet's tuples had a number nobody read.** It now says how long before the picture a string changed, which is how a stroke and a
  wave can be caught half-way.

## Verification performed

2026-12-27, Fedora 45. The light tests, the reduced motion test and the lost stroke's test each failed on the code before their fix.

**On the Redmi,** profile build, dev flavour, over Wi-Fi on battery, in a room with some sound, old and new builds alternated:

| Listening, 10 s | All of the app | Dart | Raster | Frames: build, raster (median / 99th percentile) |
|---|---|---|---|---|
| Before, 3 runs | 67–84 % | 18–23 % | 26–34 % | 0.7 / 1.4, 2.7 / 5.5 ms |
| After, 4 runs | 81–90 % | 23–26 % | 31–35 % | 0.7 / 1.9, 2.5 / 5.0 ms |

- One of the old runs is far under the other two. Without it the two builds cannot be told apart, and Dart may be a point or two dearer.
- **Filmed** as listening starts: the string is struck low, the bend runs up, comes back on the other side, and settles. And with the phone's own A4:
  it coils, locks, one crest of light runs the sweep, and the strobe waits unlit once the tone stops.
- `just test-integration-android`: 5 of 5, L1, L2 and L11 among them.
