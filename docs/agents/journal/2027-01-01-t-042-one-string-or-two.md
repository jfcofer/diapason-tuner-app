# 2027-01-01 — t-042-one-string-or-two

**Agent:** Claude Code (Opus 5.6)  **Task:** T-042, T-023, T-044  **Milestone:** M3

## Done
- A harmonic at the 5th, 7th or 12th fret shows its note (`adr/0052`). A real low E with an A no longer shows an A1 (`adr/0053`).
- Rust 1.101.0 (`adr/0051`), and for the first time in the app too: cargokit had been using whatever "stable" was installed.
- Statements that were no longer true, in `ARCHITECTURE.md`, `AUDIO_ENGINE.md` §8 and three open tasks. The haptic tick on lock had no slice to build it.

## Tried and abandoned
- **The fix the task file had sketched:** hardly any gain. It covered the smaller of two causes.
- **The share of one partial in a short window:** two strings are one peak there.
- **The fundamental as proof of a string:** a harmonic keeps as much of it as a low E through the phone. The third partial tells.
- **Power halfway between a reading's multiples, for the fourth:** gone in exactly the frames that lock.
- **Flagging the octave as ambiguous when the two windows disagree:** it changed no frame that was wrong.

## Surprises
- **Printing why each frame was withheld took minutes and overturned the task's diagnosis.** Do that before the first idea, not after the second.
- The chain had read the fourth's true common period, 27.4 Hz at 0.99 clarity, for 300 ms, and then forgot it.
- `T-023`'s unequal strums had been fixed by an earlier change and nobody had looked. They are gated now.
- The plan for this session said that the 5th fret fails as badly as the 7th. It does not: most of that blank is the silence before the first pluck.
- **A failed Android build passed for a good one:** `just … | tail` hides the exit code, and `check-android-release` reads whatever bundle is there. CI caught it.
- Cargo 1.101 puts test and bench binaries elsewhere. A copy from `target/release/deps` would have been an old build.

## Left for next session
- The owner's verdict on the phone, and the two device runs STATE names.
- `T-033b`, whose plan needs the owner. Its file is new.
