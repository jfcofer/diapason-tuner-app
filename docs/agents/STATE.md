# STATE — updated 2027-01-01 (harmonics and a real fourth read right; Rust 1.101.0)

> The current truth. Rewritten at the end of every session. Budget: 120 lines.
> Agents: run `just session-start`, read this, then the active task file. PR and merge state lives
> there, not here: `docs-check` rejects a PR number outside the **In flight** line (`T-034`).

## Where we are

**A real guitar reads on the phone,** and the tuner listens by itself after one consent (`adr/0036`). **The tuner has its real screen:** a string
that moves as a struck string does and coils into the strobe (`adr/0047`, `T-043`), in both themes. By the owner's decision
(2026-11-01, `T-024`) the work is the vertical slice `T-026`–`T-032`, which crosses M1, M2 and M3 (`docs/ROADMAP.md`) before they
close. **1.0 is Android only** (`adr/0035`). **CPU on an A55 is under its fail line and over its target,** by the owner's
decision (`adr/0039`), as a share of a core at full speed (`AUDIO_ENGINE.md` §1). **Status:**

- **In flight:** none. `just session-start` prints open and merged PRs, read live.
- **`main` is protected** (ruleset `24468437`, no bypass): PR, six green checks, rebase-only.
- **Hardware:** Fedora 45 host; **Redmi 23117RA68G** (Android 16, arm64), the one reference device, over Wi-Fi (`just phone`).
  Emulator for lifecycle only, **never** latency. No Mac, no iPhone: iOS is post-1.0 (`adr/0035`).

## Active task

**`docs/agents/tasks/T-033b-the-other-states.md`** (todo): `too loud`, the route-change indicator, the haptic tick on lock, and the low-power rates.
It needs a peak from the engine, so its plan needs the owner's approval first.
**Waiting on the Redmi and a person:** `T-042` (the owner plays harmonics at the three frets, and a low E with an A); `T-002d` (L3/L4 need a call, L10 the silenced mic); `T-039` (a recording of a real hum). The owner's takes are in `~/.local/share/diapason/captures/` on their machine, with the archive the
`phone` fixtures were cut from.

## What exists now

- **Pub workspace:** 8 members. **Cargo:** `dsp`, `engine`, `audio_io`, `session`, `xtask`, `ffi`.
- **CI** (`docs/CI_RELEASE.md` §1): six jobs, every step a `just` recipe, toolchain from
  `tools/versions.env`, SHA-pinned actions, weekly Dependabot and a weekly `just deny`. **The gate:** `just verify`. **iOS
  project** from `just ios-project`; never edit `project.pbxproj` by hand.
- **`AAudioBackend`** (`T-002b`): duplex as two AAudio streams on one clock, device-tested with
  `just test-android-device`, linted by `lint-rust-android`. Shared, never MMAP, on the Redmi.
- **Session** (`adr/0022`): a sans-IO `Supervisor`, its thread and the analysis thread (`adr/0041`); Dart sees `EngineHandle`. With no stream open
  nothing runs: it answers each request once (`adr/0050`).
  `verifyEngineContract` binds fake and real engine; on a device: `just test-integration-android`.
- **Tuner screen** (`T-002d`, `T-031`, `T-033a`): `engineTarget` policy, `Listening` (consent and pause), `TunerSignal` (the one listener to the
  readings: note, cents, strobe, what is said aloud, keep-awake), `StageLog` in dev, which also times frames. The engine's panel is behind a button.
- **Design system** (`T-033a`): `core_ui` has the tokens, one bundled face, `StrobeArc` and its shader. A test holds `DESIGN_SYSTEM.md`'s tables to
  the code. **Goldens** come from CI: `just goldens-update` (`adr/0048`). `StrobeClock` and its law are in `core_domain`. `package:feature_tuner/testing.dart` has its fakes. Matrix status: §5's table.
- **Engine core** (`T-002a`): `Engine::prepare` → `(Engine, Processor)` over `rtrb`/`triple_buffer`. **With the tuner** (`T-027`,
  `T-028`): `Engine::prepare_tuner` adds an `Analyzer`, whose `pump()` returns a `Reading`, lock included.
  **On the phone without an install:** `just test-android-device` runs the whole session for a minute (`T-029`).
- **Pitch** (`T-003a`–`c`, `f`, `T-014`, `T-021`): `Mpm`, `chain::Front` (RT) / `chain::Analysis`
  (`adr/0028`); octave guard, verifiers (`0029`, `0031`, `0038`); ±0.09 ¢. Needle (`0032`,
  `Frame::display`) and lock (`0049`, `dsp::lock`, held to recordings), gated on §1's latency rows. Chords (`0033`, `0034`, `0053`): `Frame::held`.
  Harmonics (`0052`).
  **Recordings** (`adr/0030`, `0037`): `cargo xtask fixtures import|reference|check`, `recorded.rs`.

**Decisions:** `docs/adr/README.md` is the index. Read the ADR before touching its area, and do not
re-litigate one without a new ADR. **Traps a session would otherwise re-discover:** `docs/DEVELOPMENT.md`
§6; read it before your first build.

## Known gaps (not blocking)

- **Owed to the phone since 2027-01-01:** `just test-android-device --release` and `just bench-android`, on Rust 1.101.0 (`adr/0051`) and the new chord rules.
- **CI leftovers** (`T-004`): unpinned `just`, cargo-nextest, cargo-deny and cargo-ndk, Xcode; AAB manifest; `Podfile.lock`. **`T-017`**
  (SwiftPM) is blocked by `adr/0035`, which also says what happens if a Flutter bump forces it.
  **`permission_handler` at 12** (13 needs compileSdk 37): `T-018`.
- **Rust crate licences** (M6), **`appLifecycleProvider`** moving down (M4): in `ROADMAP.md`.
  `T-002f`: **a stall's input queued as latency** (`adr/0025`); the Redmi refuses output FAST.
- **The library gates judge only a window of each recording:** `steel_a2` shows a wrong octave as known on 2 frames
  outside its own (`T-035`). Only the `phone` set is judged whole.
- **Chords:** a real fifth struck from silence can show a note neither string plays (`T-023`);
  ceilings in `adr/0033` and `0034`, all accepted by the owner.
- **A pitched hum that starts under a note stays shown,** as does one over −50 dBFS at launch, and keeps the screen on (`T-039`).
- **Latency:** every range is within its target on the ledger, and so are High and Mid with what the phone measured (§1). The input's own
  20 ms is an estimate until `T-002f`. **The host bench baseline predates
  `T-020`:** newer `chain/*` benches are reported, not gated (Next up). Both were recorded with Rust 1.98.
- **The Redmi's thermal status is unreliable:** 3 at 37 °C skin, 0 at 41 °C. Compare builds by alternating them, not across days.
- **`just capture`'s limits** (`T-026`): silent-take rejection is unproven, as the one attempt was kept near the
  room's level. Zero input xruns prove nothing: the shared path always reports 0, so lost input is invisible (`adr/0041`).
- **A harmonic with another string ringing along** (over about 15 % of the power) still blanks (`adr/0052`).
- **The fixtures have 0.4 MiB left of their 10** (`adr/0030`): room for one cut. More need a decision.
- **Every word on the screen is English in the code,** while the app declares Spanish. `ROADMAP.md` has it in M6; each new screen adds to it.
- **A note that stops dead can fade with cents that belong to its end:** "+16 cents" over "In tune, steady", for the 150 ms of the fade. Seen as the
  phone's own tone was switched off (2026-12-27). A string decays, and has not shown it.
- **`too loud` and `too quiet` have no display:** both need more of the engine than its RMS (`T-033b`).

## Open questions

| Question | Needed by | Notes |
|---|---|---|
| Monetisation model | M6 | Must not introduce ads, analytics or network calls (`PRODUCT_SPEC.md` §6) |
| While two strings ring loud, hold the old note until it decays (> 1.5 s), or show nothing? | M3 | `adr/0033` holds, as `PRODUCT_SPEC.md` §2 says. Real chords differ from the library's (`T-026`): decide it with `T-023` |
| A second Android OEM before release? | M7 | `adr/0035`: one phone is all the evidence until M7's closed test. A Samsung or a Pixel would show input-preset and latency differences early |

## Next up (in order)

1. **`T-033b`** (the rest of the tuner's states, and the haptic tick). Its plan needs the owner.
2. **`T-002e`** and `T-002f`, then `T-033c`. `T-002d`'s rows and `T-042`'s verdict whenever the Redmi is attached.
3. **`T-023`** (a fifth from silence). Host work, on the owner's takes. `adr/0034` lists what has failed.
4. **To close M2:** `T-003h`; and, on a quiet host, the owner's `just bench`, then `just bench-baseline`
   (it adopts `chain/smooth`, `chain/chord`, `chain/strum`, `chain/weak`; `T-019`'s hook). `T-004` as slices need it.
