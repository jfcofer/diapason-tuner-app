# 2026-12-24 — t-036-cpu-and-the-live-path

**Agent:** Claude Code (Opus 5.6)  **Task:** T-036, T-027, T-028  **Milestone:** M2, M3

## Done
- `T-036`: the tuner's CPU on the Redmi's A55 is under the fail line on every bench, with byte-identical readings (`adr/0039`).
- `T-027`, `T-028`: the callback's front end, the ring and a thread-less analyzer, offline (`adr/0040`). The shipped app does not
  use them until `T-029`.
- shellcheck pinned; a pipefail race in `check-deps.sh` closed; `build_runner` held until `T-038`; `pubspec.lock` put right.

## Tried and abandoned
- **FIR sums read forwards, unfolded, and in eight lanes.** All vectorise, and none beats four folded lanes on an A55. What is left
  is moving `f64`s through a narrow core, not arithmetic.
- **Asking AAudio for 48 kHz in `T-027`,** as its notes said. `PLATFORM_AUDIO.md` §2 says why not. Left to `T-029` as a decision.
- **Judging the overflow test by ±5 ¢ from the first frame.** It failed at 110 Hz, and the chain was right: a tone that starts
  mid-wave settles over the ledger's 50 ms, and the first callback after the stall is dropped too.

## Surprises
- **A weak low E cost 19 % of an A55,** over the fail line. `chain/weak` was added in `T-035` and had never run on a phone.
- **A green CI had been using other packages than `pubspec.lock` names** since the pigeon PR: `T-038` has the details.
- **The Redmi reported thermal status 3 at 37 °C skin,** and status 0 at 41 °C in `T-026`. Do not read the status alone. Alternating
  old and new binaries on one cluster made the comparison safe either way.
- **An input underrun looks like sound to the analyzer.** The review found it: `audio_io` pads a short read with zeros and counts
  on, so no gap shows. It is `T-029`'s now. The same review planted bugs in the new code, and five survived the first tests.
- `just a b` passes `b` to `a` when `a` takes an argument: `just test-rust doc-rust` runs no tests, and says so.

## Left for next session
- `T-029`. Then `T-030`, `T-031`.
