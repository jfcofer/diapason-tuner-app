# 2026-12-27 — t-043-a-real-string

**Agent:** Claude Code (Opus 5.6)  **Task:** T-043, T-041  **Milestone:** M3, M4

## Done
- The string moves as a struck one does: four modes, a bend that runs up and comes back turned over, and a slow sway in a quiet room.
- The light of a glint and of a lock's wave is where it should be on every renderer. Reduced motion holds for a string struck, arriving or let go.
- With no stream open nothing runs: paused went from 4.5 % of a core to none (`adr/0050`).
- `docs-check` judges the backends that `PLATFORM_AUDIO.md` names. It listed two that never existed.

## Tried and abandoned
- **A stroke that adds speed.** It could stop a string that was swinging the other way.
- **A stroke judged mode by mode, on a string already loud.** It went past the note's clearance, and lowering the numbers only moved the failure.
- **Reading the GPU's load on the Redmi,** to say what drawing only the string's strip saves: `adb` is not permitted to.

## Surprises
- **The goldens had recorded a fault as right.** `pow` of a negative number is undefined in GLSL. The renderer that draws the goldens lit everything behind the
  light, and the phone's Mali did not. A golden says that a picture has not changed, not that it is right: the test that caught this reads the light itself.
- `stopTone` is not a harmless way to ask a stopped session for a snapshot: it forgets the tone kept for the next start.
- `adb` lists the phone twice after `just phone` connects it again by address, so bare `adb` refuses. The repo's scripts pick one, as `T-040` made them.

## Left for next session
- `T-042`, whose plan needs the owner. Rust's pin is three releases behind (`STATE.md`, Known gaps).
