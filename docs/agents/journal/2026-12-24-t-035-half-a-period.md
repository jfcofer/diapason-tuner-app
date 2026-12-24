# 2026-12-24 — t-035-half-a-period

**Agent:** Claude Code (Opus 5.6)  **Task:** T-035, T-037  **Milestone:** M2

## Done
- `T-037`: `just deny` green again, a weekly run of it, Maven downloads cached in CI, `dsp` optimised in dev builds,
  `doctor` and four scripts fixed. `T-038` written.
- `T-035`: a real low E no longer shows E3 as known (`adr/0038`). The owner's first two phone fixtures (`adr/0037`).

## Tried and abandoned
- **The third partial as proof of a string below.** It looked best on single notes (28 wrong frames of 1,736 left) and
  passed all 158 tests. The real fifth then showed A1 as known on 798 frames, from 41. Only the chord takes showed it.
- **Exempting "came from an octave below" at once:** a misread low E writes that history itself.
- **Withholding "known" from the guard's memory too:** a fifth's A2 then never locks, and the chord rules go blind.
- **A refined peak at 2τ on every frame:** 12 to 30 % dearer. The raw NSDF at the two lags decides most frames for free.
- Timing benches right after a test run: 10 to 20 % of noise. Alternating prebuilt binaries on one pinned core worked.

## Surprises
- **`main` had been unmergeable for weeks and nothing said so.** Three red Dependabot PRs each looked like their own
  problem. One was a real incompatibility, two were rate limits, and all three also hid yanked crates.
- **"No library recording ever showed this" (`T-035`) was wrong.** `steel_g3` had it on 142 frames, outside its window.
- `dsp`'s tests took over 100 s only because they ran unoptimised. The first attempt to measure that was void:
  `cargo --config … nextest` does not pass the setting on. `cargo nextest run --config …` does.
- One scoring run compared a build whose edit had failed to apply. Matching numbers were the only sign.

## Left for next session
- The Redmi: `T-036`'s bench, with `chain/weak`.
- `e2` is blank on nearly half its frames, before and after. Nobody has asked why yet.
