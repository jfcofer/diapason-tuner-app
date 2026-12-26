# 2026-12-25 — t-033a-the-string-and-the-strobe

**Agent:** Claude Code (Opus 5.6)  **Task:** T-033a, T-032, T-016  **Milestone:** M3

## Done
- The tuner's screen: one string that trembles with the room, coils into the two-band strobe on a note, and uncoils some seconds after it.
- `StrobeClock` and the law of its rate, tokens, two faces, one shader, goldens with a way to regenerate them, typed routes.
- Three flickers the text screen already had, each with a test that failed first: the note near 50 ¢, the intonation at 3 ¢, an attack's blanks.
- What holds it from here: a test compares `DESIGN_SYSTEM.md`'s tables with the code, `check-deps` rejects a raw colour or font outside
  `core_ui`, and `just goldens` fails when it finds none.

## Tried and abandoned
- **The shader under its plain asset key:** found in an app, not in the package's own tests. Under `lib/`, with the `packages/` key, both find it.
- **Cutting the sweep's ends only once it is coiled:** on a wide window the string wrapped around the circle mid-coil and showed a seam.
- **`Hanken Grotesk` and `Geist`** for the text: the first has no tabular figures, and the second is a third family for nothing.

## Surprises
- `DESIGN_SYSTEM.md` promised a widget book and `just icons`, and `REPO_LAYOUT.md` the widget book too. Neither ever existed. Both docs are corrected.
- `T-039` was in-progress with nothing anyone could do on it: it waits for a recording, so it is blocked.

## Left for next session
- The Redmi was at 9 %, then in a call: CPU, frame times with a note, the lifecycle rows, and the owner's judgement of the stall are still to do.
- **Look at what the phone is doing before launching anything on it.** This session opened the app over a call.
