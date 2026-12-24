---
id: T-037
title: Make main mergeable again, and keep it so with nobody working
status: done
milestone: M2
owner: claude
created: 2026-12-24
---

## Goal

Seven weeks without a merge left `main` unable to take one. `just deny` failed on three `serde_json` advisories and four
yanked crates, so every PR was red whatever it changed. `STATE.md` said nothing, because nothing in the repo looks
between PRs. Repair it, close the holes that hid it, and clear the drift found on the way.

## Context

Read: `docs/CI_RELEASE.md` §1, `deny.toml`, `tools/doctor.sh`, `tools/docs-check.sh`. Earlier passes: `T-034`, `T-022`.
Found while planning `T-035`, which cannot go green without this, so both land in one PR.

## Acceptance criteria

- [x] `just verify` passes; all six CI jobs green.
- [x] `just deny` passes with an empty `ignore` list.
- [x] A weekly run of `just deny` on `main`, by the same recipe.
- [x] Dependabot no longer proposes a `very_good_analysis` the pinned Dart cannot resolve; `T-038` lifts that.
- [x] The ktfmt jar and Gradle's downloads are cached in CI, and the jar is still checked against its pin.
- [x] `dsp`'s tests run optimised, with the same number of tests and the no-allocation trap still armed.
- [x] `doctor` reads Flutter's version under a notice, and the self-test fails on the old parsing.
- [x] No script forces a recursive delete, and `docs-check` fails on a planted one.
- [x] `TESTING.md` and `CI_RELEASE.md` agree about miri; the unused member lockfile is gone.

## Out of scope

The Flutter bump (`T-038`). The other CI tool pins (`T-004`). The bumps Dependabot already proposes.

## Implementation notes

- **Lockfile only:** `serde`, `serde_core`, `serde_derive`, `serde_json`, `pin-project-lite`. The advisories were in
  tooling and tests; nothing shipped links `serde_json`.
- **`packages/audio_engine/rust/Cargo.lock`** was a leftover of the scaffold. Cargo reads the workspace's lockfile, and
  cargokit's `crate_hash.dart` adds the file only if it exists.
- **The `doctor` misreading** happened once, on 2026-12-24 ("have , need 3.47.1"), and passed on the next run. A notice
  printed above the version explains it, but was not captured. The self-test plants one.

## Verification performed

- 2026-12-24, Fedora 45: `cargo deny check` on `main` failed with the three advisories, and passes here.
- 227 tests before `T-035` added any, the number CI ran on `main`. `dsp`'s 158 took over 100 s before (stopped there) and
  9.8 s after. The canaries in `dsp`'s and `engine`'s `no_alloc.rs` still fail on a planted allocation.
- With the old parsing put back, the self-test fails on "Flutter version under a notice". A planted `rm -r --force` in a
  script fails `docs-check`.
- The caches and the weekly workflow can only be seen working on GitHub: `actionlint` passes, and no more is claimed.
