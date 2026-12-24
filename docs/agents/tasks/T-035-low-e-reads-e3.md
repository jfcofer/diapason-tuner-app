---
id: T-035
title: A real low E on the phone shows E2, never E3 with its octave known
status: done
milestone: M2
owner: claude
created: 2026-11-02
---

## Goal

On the Redmi, an open low E shows E3 with its octave marked known on 8–18 % of its frames, in five of six takes
(`T-026`). A beginner tuning that string to E3 would break it. `PRODUCT_SPEC.md` §2 promises the display does not
flip octaves, and no library recording was known to show this. Why they differ is part of this task.

## Context

Read: `T-026`'s capture table, `docs/AUDIO_ENGINE.md` §2–§3, `docs/adr/0029`, `docs/adr/0031`,
`rust/crates/dsp/src/range.rs` (`RangeSelector::observe_verifier`, `tests_octave`), `rust/crates/dsp/src/octave.rs`.
The `dsp-engineer` agent's scope. Rust DSP work, so it needs the owner's approval of a plan first (`AGENTS.md` §3).

- **What is known:** nearly every E3 frame is in High. In Mid the string reads E2. The takes' fundamental sits 12.8–
  17.0 dB under the second partial, where the library's E2s sit 0.1 above to 9.4 under.
- **What is not:** why the selector leaves Mid, why the Low and Mid verifiers do not bring it back, and why the
  guard calls E3's octave known. `e2_soft` (−12.8 dB) fails and `e2_hand` (−13.8 dB) barely does, on one take, so
  the ratio alone does not explain it. Nor is the phone shown to be the cause (`T-026`). `g3`'s six G4 frames, in
  High, may be the same bug: check them.
- **Fixtures need a decision first.** `adr/0030` rejected owner recordings, calls phone recordings a later task,
  has no set for them, and `xtask fixtures import` requires a library archive. A file may hold 1 MiB (about 7.3 s
  at 24-bit), with about 2.3 MiB free in all. The repo is public, and a phone hears the room.
- `MAX_HARMONIC`, `CHANGE_CENTS` and the leap rule were all set against library recordings and synthetic signals.
- Takes: `~/.local/share/diapason/captures/2026-11-02/` on the owner's machine. `just replay <wav> mid 40`.

## Acceptance criteria

- [x] `just verify` passes; all six CI jobs green.
- [x] A new ADR, superseding that part of `adr/0030`, allows the owner's phone recordings: their licence, source
      and set, and what `xtask fixtures` does for them. The tooling matches it. **`adr/0037`.**
- [x] A cut of a failing take, chosen by the owner, is in `fixtures/audio/` under that ADR, with its reference,
      and fails first. So does a cut of a take that passes today, as the control. **`phone_e2`, `phone_a2`.**
- [x] Those fixtures gate: on low E, no frame shows E3 with its octave known, on the estimate or the needle.
- [x] `g3`'s G4 frames are explained, and fixed if they are this bug. **They are: 6 to 0.**
- [x] Every other take replays no worse, with the table in `T-026` re-measured and recorded here. **On what it asks,
      no wrong octave known. The costs are below.**
- [x] Every library gate in `recorded.rs` and `tests/chain.rs` still holds, or the change is recorded.
- [ ] `just bench` and `just bench-android` show what the fix costs; the figure goes to `T-036`. **Closed:** measured on
      the host. No phone was attached, and `T-036`'s first criterion is the same phone run.

## Out of scope

Chords (`T-023`). The cost of `Analysis` (`T-036`), except what this adds.

## Implementation notes

**The cause,** which the open questions above share: at half its period a string's NSDF is `(E_even − E_odd) / E`. This
guitar's odd partials fall under about 5 % of its energy, so half the period passes `Mpm`'s 0.9. Mid then reads E3, which
is above its band, so the selector leaves. As High's verifier it reads E3 again, so nothing brings it back, and the octave
becomes known. The first partial's level alone did not explain it because the third counts too.

**It is not the phone's alone.** "No library recording ever showed this" was wrong: `steel_g3` showed a known G4 on 142
frames after its judged window, `steel_a2` on 2 (still there) and `nylon_e4` on 1. The gates look only inside the window.

**The rule is `adr/0038`:** `chain::Analysis::fundamental`, one place, for the selected range, the verifiers and the watcher.

**Needle frames, replayed from home Mid** (before → after; `T-026`'s table is the before):

| Take | Right | Octave off, flagged | **Octave off, known** | Other note | Blank |
|---|---|---|---|---|---|
| `e2` | 258 → 999 | 406 → 211 | **410 → 0** | 41 → 5 | 1173 → 1039 |
| `e2-2` | 1267 → 1662 | 281 → 143 | **251 → 0** | 4 → 3 | 559 → 554 |
| `e2_repeat` | 2493 → 3475 | 675 → 180 | **380 → 0** | 68 → 69 | 766 → 657 |
| `e2_repeat-2` | 2664 → 3313 | 442 → 169 | **326 → 0** | 54 → 57 | 709 → 656 |
| `e2_soft` | 2509 → 2987 | 465 → 417 | **367 → 0** | 50 → 50 | 253 → 190 |
| `e2_hand` | 2937 → 2941 | 138 → 129 | **2 → 0** | 18 → 18 | 110 → 117 |
| `a2` | 3495 → 3484 | 16 → 25 | 0 → 0 | 1 → 1 | 165 → 167 |
| `d3` | 2529 → 2518 | 0 → 11 | 0 → 0 | 0 → 0 | 65 → 65 |
| `g3` | 951 → 944 | 0 → 10 | **6 → 0** | 0 → 0 | 238 → 241 |
| `b3` | 809 → 802 | 0 → 7 | 0 → 0 | 0 → 0 | 284 → 284 |
| `e4` | 852 → 850 | 26 → 28 | 0 → 0 | 21 → 21 | 501 → 501 |

**What it costs, plainly.** True notes lose 2–11 frames a take to an octave below, flagged. The fifth's right frames fell
from 1751 to 1653, and its blank ones rose from 1352 to 1428. `e2` is still blank on nearly half its frames, which this
did not set out to fix.

**Tried and dropped,** each on a measured regression: `adr/0038`'s rejected options. The 0.98 was not tuned to a best value
on these takes. An early version tried 0.98, 0.99 and 1.0, and none was better on every take.

## Verification performed

2026-12-24, Fedora 45 host (rustc 1.98.0). No device attached.

- **Red, then green:** on the old code `phone_e2` shows 195 wrong frames and three of the new or tightened tests fail. On
  the new code all pass. `phone_a2` and `a_real_octave_is_not_taken_for_the_string_below_it` pass on both.
- All 17 takes replayed before and after with `just replay`'s binary. The before reproduces `T-026`'s table exactly.
- **Cost,** old and new bench binaries alternated on one pinned core, median of three, µs per 10 ms block: `chain/analysis`
  99.9 → 97.2, `chain/chord` 186.0 → 183.7, `chain/strum` 98.5 → 97.5, `chain/weak` 219.4 → 194.3. Runs vary by about 20 %.
