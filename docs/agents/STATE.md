# STATE — updated 2026-12-24 (T-035: a real low E reads E2; T-037: main can merge again)

> The current truth. Rewritten at the end of every session. Budget: 120 lines.
> Agents: run `just session-start`, read this, then the active task file. PR and merge state lives
> there, not here: `docs-check` rejects a PR number outside the **In flight** line (`T-034`).

## Where we are

**The app cannot show a note yet:** nothing outside its own tests calls `dsp::chain`. By the owner's
decision (2026-11-01, `T-024`) the next product work is the vertical slice `T-026`–`T-032`, which crosses
M1, M2 and M3 (`docs/ROADMAP.md`) before they close. **1.0 is Android only** (`adr/0035`).
`T-026` measured the detector on the phone, and two gates failed. **A real low E no longer shows E3 as known**
(`T-035`, `adr/0038`). **CPU on an A55 is still over budget** (`T-036`), and the slice waits on it. **Status:**

- **In flight:** none. `just session-start` prints open and merged PRs, read live.
- **`main` is protected** (ruleset `24468437`, no bypass): PR, six green checks, rebase-only.
- **Hardware:** Fedora 45 host; **Redmi 23117RA68G** (Android 16, arm64), the one reference device.
  Emulator for lifecycle only, **never** latency. No Mac, no iPhone: iOS is post-1.0 (`adr/0035`).

## Active task

**`docs/agents/tasks/T-036-cpu-on-the-a55.md`** (blocked: it starts with a bench on the Redmi). **With no phone attached,
take `T-038` or `T-023`,** both host work. **Also waiting on the Redmi:** `T-002d` (L3/L4, L10). The owner's takes are in
`~/.local/share/diapason/captures/` on their machine, with the archive the `phone` fixtures were cut from.

## What exists now

- **Pub workspace:** 8 members. **Cargo:** `dsp`, `engine`, `audio_io`, `session`, `xtask`, `ffi`.
- **CI** (`docs/CI_RELEASE.md` §1): six jobs, every step a `just` recipe, toolchain from
  `tools/versions.env`, SHA-pinned actions, weekly Dependabot and a weekly `just deny`. **The gate:** `just verify`. **iOS
  project** from `just ios-project`; never edit `project.pbxproj` by hand.
- **`AAudioBackend`** (`T-002b`): duplex as two AAudio streams on one clock, device-tested with
  `just test-android-device`, linted by `lint-rust-android`. Shared, never MMAP, on the Redmi.
- **Session** (`adr/0022`): a sans-IO `Supervisor` plus one thread; Dart sees `EngineHandle`.
  `verifyEngineContract` binds fake and real engine; on a device: `just test-integration-android`.
- **Tuner lifecycle** (`T-002d`): `engineTarget` policy, `AppLifecycle` seam. Matrix status: its §5 table.
- **Engine core** (`T-002a`): `Engine::prepare` → `(Engine, Processor)` over `rtrb`/`triple_buffer`.
- **Pitch** (`T-003a`–`c`, `f`, `T-014`, `T-021`): `Mpm`, `chain::Front` (RT) / `chain::Analysis`
  (`adr/0028`); octave guard, verifiers (`0029`, `0031`, `0038`); ±0.09 ¢. Needle and lock (`0032`,
  `Frame::display`, `dsp::lock`), gated on §1's latency rows. Chords (`0033`, `0034`): `Frame::held`.
  **Recordings** (`adr/0030`, `0037`): `cargo xtask fixtures import|reference|check`, `recorded.rs`.

**Decisions:** `docs/adr/README.md` is the index. Read the ADR before touching its area, and do not
re-litigate one without a new ADR. **Traps a session would otherwise re-discover:** `docs/DEVELOPMENT.md`
§6; read it before your first build.

## Known gaps (not blocking)

- **CI leftovers** (`T-004`): unpinned cargo-ndk, Xcode; AAB manifest; `Podfile.lock`. **`T-017`**
  (SwiftPM) is blocked by `adr/0035`, which also says what happens if a Flutter bump forces it.
  **`permission_handler` at 12** (13 needs compileSdk 37): `T-018`.
- **Rust crate licences** (M6), **`appLifecycleProvider`** moving down (M4): in `ROADMAP.md`.
  `T-002f`: **a stall's input queued as latency** (`adr/0025`); the Redmi refuses output FAST.
- **The library gates judge only a window of each recording:** `steel_a2` shows a wrong octave as known on 2 frames
  outside its own (`T-035`). Only the `phone` set is judged whole.
- **Chords:** a real fourth shows a note neither string plays (`T-023`, re-scoped by `T-026`);
  ceilings in `adr/0033` and `0034`, all accepted by the owner.
- **A2 → low B, 12 dB under, 44.1 kHz:** 1.9 ms past its 190 ms target (§1). **No bench baseline
  since `T-020`:** `chain/smooth`, `chain/chord`, `chain/strum`, `chain/weak` reported, not gated (Next up).
- **`just capture`'s limits** (`T-026`): silent-take rejection is unproven, as the one attempt was kept near the
  room's level. Zero input xruns prove nothing if the Redmi's path always reports 0.
- **`router.dart` uses plain `GoRoute`s**, not the typed routes `AGENTS.md` §7 requires: `T-016`.

## Open questions

| Question | Needed by | Notes |
|---|---|---|
| Monetisation model | M6 | Must not introduce ads, analytics or network calls (`PRODUCT_SPEC.md` §6) |
| Font licences confirmed for bundling | M3 | `DESIGN_SYSTEM.md` §1 assumes OFL faces |
| While two strings ring loud, hold the old note until it decays (> 1.5 s), or show nothing? | M3 | `adr/0033` holds, as `PRODUCT_SPEC.md` §2 says. Real chords differ from the library's (`T-026`): decide it with `T-023` |
| A second Android OEM before release? | M7 | `adr/0035`: one phone is all the evidence until M7's closed test. A Samsung or a Pixel would show input-preset and latency differences early |
| Rates other than 44.1/48 kHz | `T-027` | `RangeTable::new` rejects them. `T-027` asks AAudio for 48 kHz so it resamples; any other rate reports the tuner unavailable |

## Next up (in order)

1. **`T-036`:** re-bench on the Redmi, `chain/weak` included, then the owner's decision on CPU on the A55. `T-027` waits.
2. **`T-038`:** Flutter 3.50 and Dart 3.14. Needs no phone until its last check. Dependabot holds a lint package back for it.
3. The slice: **`T-027` → `T-028` → `T-029` → `T-030`**, host-testable without the
   Redmi, then **`T-031`** (a real note, measured latency) and **`T-032`** (a stall on a real string).
4. **`T-023`** (a real fourth shows a note neither string plays). Host work, on the owner's takes.
5. **`T-033`** (the strobe display), which also holds `T-016`, `T-002e` and `T-002f`. `T-002d`'s rows
   whenever the Redmi is attached.
6. **To close M2:** `T-003h`; and, on a quiet host, the owner's `just bench`, then `just bench-baseline`
   (it adopts `chain/smooth`, `chain/chord`, `chain/strum`, `chain/weak`; `T-019`'s hook). `T-004` as slices need it.
