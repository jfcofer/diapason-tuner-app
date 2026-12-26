# Testing strategy

This document owns **what each kind of change must prove**. The rule of thumb: the further from the
audio callback, the cheaper the test and the more of them there are; the closer to it, the more
deterministic the test must be.

## 1. What proves what

| If you change… | You must add or update… |
|---|---|
| `rust/crates/dsp` | Unit tests + a fixture-based accuracy assertion + a criterion bench |
| `rust/crates/engine` | Offline-backend scheduling/state tests, and the no-alloc test if the RT path changed |
| `rust/crates/audio_io` | A backend conformance test (the shared suite every backend must pass) |
| The FFI surface | A roundtrip test in Dart against the real engine, plus regenerate bindings |
| `core_domain` | Dart unit tests against `fixtures/note_table.json` |
| `core_ui` | Golden tests: 3 widths × 2 themes, plus a contrast assertion |
| `feature_*` | View-model unit tests against `FakeAudioEngine`; widget tests for each declared state |
| Lifecycle / permissions | An integration test row in the matrix (`PLATFORM_AUDIO.md` §5) |

## 2. Rust

- Runner: `cargo nextest`. Lints: `clippy -D warnings`, `pedantic` on `dsp`.
- Supply chain: `cargo deny check` (licences, advisories, bans, duplicate versions) in CI.
- **Property tests** (`proptest`) for the pure functions where the invariant is clearer than any
  example: cents↔frequency roundtrips, temperament tables summing correctly, fixed-point phase
  accumulation never losing a beat over arbitrary tempo sequences.
- **Fixture accuracy tests**: every fixture, synthesised in code or recorded in `fixtures/audio/`
  (`adr/0027`), has an expected pitch: its f₀ if synthesised, its harmonic consensus if recorded
  (`adr/0030`). A test either asserts an `AUDIO_ENGINE.md` §1 budget, or records
  a measurement under a regression ceiling and names the task that owns the budget for it. These
  are the tests that decide whether the app is good. Recordings (`dsp/tests/recorded.rs`) are held
  to the harmonic consensus `cargo xtask fixtures reference` measured, which shares no code with the
  detector. **Whatever judges a note (the gate, the lock, the needle) is tested on recordings too:** steady
  tones and white noise hid a fault of the gate (`adr/0046`) and one of the lock (`adr/0049`) until a
  person played. `cargo xtask fixtures check`, in `just verify`, ties each WAV to its source, licence
  and hash (`adr/0030`, `fixtures/audio/README.md`).
- **No-allocation test**: 10 s of audio through `OfflineBackend` with `assert_no_alloc` armed.
- **Scheduling test**: 30 minutes of offline audio, 47 tempos, every onset on its exact sample
  index. Zero tolerance — this test exists to make drift impossible to reintroduce.
- **Benches**: criterion, in `rust/crates/dsp/benches/`. `just bench` fails a regression over 10 %
  against the baseline `tools/bench-compare.sh` names; how it is recorded is in that script.
- `miri` over the `unsafe` blocks is planned, not running: `CI_RELEASE.md` §1 says why.

## 3. Dart

- Unit and widget tests with `flutter_test` and the repo's own fakes (`FakeAudioEngine`,
  `FakeMicrophonePermission`), no mocking library. Every view model is tested against the fake
  engine, never the real one — UI tests must not need an audio device or a Rust build.
- **The fake is a contract, not a stub.** `FakeAudioEngine` and the real engine are both driven through
  the same abstract interface, and a shared conformance suite runs against both (the real one only
  in the integration job). A fake that drifts from the real engine is worse than no fake.
- **Golden tests** are the primary defence for a heavily painted UI. Run them in a pinned Linux
  environment only: the `ubuntu-24.04` CI runner with Flutter at the pin and bundled fonts only (`adr/0016`).
  They carry the tag `golden`, which `just test-dart` leaves out. When a change is meant to show, push it,
  let the `goldens` job draw the new images, fetch them with `just goldens-update`, **look at each**, and
  commit them (`adr/0048`).
- Device tests with `patrol` (`adr/0026`) in `apps/diapason/patrol_test/`, run by
  `just test-integration-android`: the real engine, the microphone dialog, Home and recents. Each
  test starts from cleared app data. Patrol cannot lock the screen or revoke a permission in
  Settings (revoking kills the app on Android), so those rows are manual, recorded with device and
  OS.
- Accessibility assertions in widget tests: `meetsGuideline(textContrastGuideline)`,
  `androidTapTargetGuideline`, `iOSTapTargetGuideline`, `labeledTapTargetGuideline`.

## 4. What we do not test

Generated code. Third-party behaviour. Exact pixel values in logic tests (that is what goldens are
for). Wall-clock timing in unit tests — **ever**: if a test needs time to pass, it uses the offline
backend's virtual clock or `fakeAsync`.

## 5. Flakiness policy

A flaky test is a failing test. It gets fixed or deleted in the same session it is noticed, and the
decision is recorded in the journal. Never `skip` a test to get a green build; if you must, it is a
blocker in `STATE.md`.

## 6. Coverage

Targets, not gates: `dsp` and `core_domain` ≥ 90 %, `engine` ≥ 80 %, features ≥ 70 %, UI whatever
the goldens plus state tests naturally reach. Coverage is a smoke detector, not a goal — 100 % on a
component with no fixture accuracy test proves nothing.

## 7. Manual verification (before each release)

The reference device for 1.0 is the Redmi 23117RA68G (`adr/0035`). The rest are wanted, not owned, and
span the range where audio behaviour differs. M7's closed test is the first evidence from them:

| Device | Why | Status |
|---|---|---|
| A budget Android | Where the fast path is denied and the CPU budget bites | **The Redmi**: its panel runs at 60, 90 or 120 Hz |
| A phone with only a 60 Hz panel | The latency ledger's display line | Not owned |
| A recent Pixel | AAudio exclusive mode, the Android happy path | Not owned |
| An Android tablet | Expanded layout | Not owned |

Manual pass: the lifecycle matrix, tuning a real instrument against a known-good reference tuner,
30 minutes of metronome against a stopwatch, TalkBack, largest dynamic type,
and both languages.
