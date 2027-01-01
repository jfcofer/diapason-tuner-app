# Architecture Decision Records

An ADR records a decision that **closes off an alternative**, together with the reasoning and the
cost. Code says what we do; an ADR says what we rejected and why — which is what stops the next
agent from "improving" a deliberate choice.

## Rules

- One decision per file, `NNNN-kebab-title.md`, numbered sequentially and never reused.
- Status: `Proposed` → `Accepted` → `Superseded by NNNN` (or `Rejected`). The line reads
  `**Status:** <status> · YYYY-MM-DD`, then optionally ` · in part superseded by NNNN` (the rest of
  the body stands) or a short note; `docs-check` holds it to that.
- **Accepted ADRs are immutable once on `main`.** To change a decision, write a new ADR that
  supersedes it and update the old one's status line only. Before its PR merges, an ADR may still
  be revised on its branch; its status line says so, and the decision date stands.
- Budget: 120 lines. If it needs more, the decision is not yet clear enough to record.
- Write one when: choosing between libraries or architectures, accepting a constraint that will be
  expensive to reverse, or deliberately doing something that looks wrong.

## Index

| # | Title | Status |
|---|---|---|
| [0001](0001-rust-owns-audio.md) | Rust owns the entire audio path | Accepted |
| [0002](0002-agent-context-system.md) | AGENTS.md as canonical contract, tiered memory | Accepted |
| [0003](0003-flutter-rust-bridge.md) | flutter_rust_bridge v2 + cargokit for the FFI boundary | Accepted |
| [0004](0004-state-management.md) | Riverpod 3 for discrete state, Listenable for continuous | Accepted |
| [0005](0005-pitch-detection-algorithm.md) | MPM/NSDF for pitch detection | Accepted |
| [0006](0006-monorepo-tooling.md) | Pub workspaces + Melos | Accepted |
| [0007](0007-domain-model-duplication.md) | Duplicate note math in Rust and Dart | Accepted |
| [0008](0008-procedural-click.md) | Synthesise metronome clicks, ship no audio assets | Accepted |
| [0009](0009-licensing-and-third-party.md) | Licensing and dependency policy | Accepted |
| [0010](0010-no-telemetry.md) | No telemetry, no network calls | Accepted |
| [0011](0011-toolchain-pins.md) | Re-pin the toolchain, make pins machine-checkable | Accepted |
| [0012](0012-frb-build-backend.md) | Keep cargokit; native assets not yet viable | Accepted |
| [0013](0013-name-and-bundle-id.md) | Locale-aware name, ASCII identifiers, `dev.jfcofer.diapason` | Accepted |
| [0014](0014-drop-custom-lint.md) | Drop custom_lint for first-party analyzer plugins | Accepted |
| [0015](0015-pin-rust-toolchain.md) | Pin the Rust toolchain to an exact release | Accepted |
| [0016](0016-goldens-environment.md) | Goldens on the pinned Ubuntu runner, no third-party container | Accepted, in part superseded by 0048 |
| [0017](0017-project-licence.md) | Project licence: FSL-1.1-ALv2 (Apache-2.0 after two years) | Accepted |
| [0018](0018-lossy-numeric-conversions.md) | Lossy numeric conversions live in one audited module | Accepted |
| [0019](0019-min-sdk-28.md) | Raise Android minSdk to 28 | Accepted |
| [0020](0020-android-audio-binding.md) | Android audio: AAudio through raw `ndk-sys`, with our own wrapper | Accepted |
| [0021](0021-panic-abort.md) | Release builds abort on panic; the FFI surface is panic-free by construction | Accepted |
| [0022](0022-stream-supervisor-crate.md) | A `session` crate supervises the stream and replays desired state | Accepted, in part superseded by 0050 |
| [0023](0023-kotlin-formatting.md) | Format Kotlin with a pinned ktfmt, kotlinlang style | Accepted |
| [0024](0024-platform-channels-and-device-capabilities.md) | Pigeon platform channels; Rust picks the preset; the session is told the permission | Accepted |
| [0025](0025-stream-tuning.md) | Grow the output buffer as session policy; discard input only at start-up | Accepted |
| [0026](0026-patrol-device-tests.md) | Device tests run through patrol, pinned with its CLI, never shipped | Accepted, in part superseded by 0045 |
| [0027](0027-synthetic-fixtures-in-code.md) | Synthetic audio fixtures are generated in code; only recordings are checked in | Accepted |
| [0028](0028-windows-hops-from-the-latency-ledger.md) | Analysis windows, hops and the decimation crossover come from the latency ledger | Accepted, in part superseded by 0029, 0042 and 0043 |
| [0029](0029-octave-guard.md) | Octave guard: provisional octaves, verified by the ranges below; supersedes part of 0028 | Accepted, in part superseded by 0031, 0033 and 0038 |
| [0030](0030-recorded-fixtures.md) | Recorded fixtures: CC0 libraries, cut exactly, held to an independent harmonic consensus | Accepted, in part superseded by 0037 |
| [0031](0031-verifiers-move-only-to-a-hidden-fundamental.md) | A verifier moves the chain down to a third or a quarter only of a pitch the range cannot see; supersedes part of 0029 | Accepted, in part superseded by 0033 |
| [0032](0032-display-smoothing-and-lock.md) | The needle: a median of five, a one-euro filter in cents bounded to the median, and a lock from the caller's cents | Accepted, in part superseded by 0033 and 0049 |
| [0033](0033-two-strings-ringing.md) | Two strings ringing: a common period has no fundamental, and the needle holds; supersedes part of 0029, 0031 and 0032 | Accepted, in part superseded by 0034 |
| [0034](0034-fifths-and-strums.md) | Fifths up and strums: a reading must be one string, by the partials it sounds; supersedes part of 0033 | Accepted |
| [0035](0035-android-only-for-1-0.md) | Android only for 1.0; iOS moves post-1.0, its seams kept | Accepted |
| [0036](0036-listen-after-one-consent.md) | The tuner listens by itself after one consent, and only while visible | Accepted |
| [0037](0037-owner-phone-recordings.md) | The owner's phone recordings are fixtures: CC0, their own set, held to the octave; supersedes part of 0030 | Accepted |
| [0038](0038-half-a-period.md) | A reading less periodic than its double is half a period: the odd partials decide; supersedes part of 0029 | Accepted |
| [0039](0039-cpu-on-the-a55.md) | The CPU budget stands; the detector does less work for the same readings | Accepted |
| [0040](0040-ring-and-analyzer.md) | The callback's front end crosses a ring of small blocks to a thread-less analyzer | Accepted, in part superseded by 0041 |
| [0041](0041-analysis-thread.md) | One analysis thread looks every millisecond, hears only what the microphone delivered, and runs the lock; supersedes part of 0040 | Accepted, in part superseded by 0043 |
| [0042](0042-reading-stream.md) | Readings reach Dart on a stream of their own, open only while somebody listens; supersedes part of 0028 | Accepted, in part superseded by 0043 |
| [0043](0043-post-readings-as-they-come.md) | A reading leaves the analysis thread as soon as it is there, at most 120 a second; supersedes part of 0028, 0041 and 0042 | Accepted |
| [0044](0044-settings-stay-on-the-phone.md) | Settings stay on the phone: stored with shared_preferences, never backed up | Accepted |
| [0045](0045-flutter-3-50.md) | Flutter 3.50.4: Material from `material_ui`, Android build tools as pins, the lockfile enforced; supersedes part of 0026 | Accepted |
| [0046](0046-the-gate-hears-a-mean.md) | The gate learns and closes on the mean level of 100 ms, and opens on one block | Accepted |
| [0047](0047-one-string-one-strobe.md) | One string coils into the strobe, which turns by the cents on the audio clock, drawn by one shader | Accepted |
| [0048](0048-goldens-come-from-ci.md) | Golden images are the ones CI drew, fetched by a recipe; supersedes part of 0016 | Accepted |
| [0049](0049-the-lock-takes-a-median.md) | The lock judges the median of 250 ms on the note the needle shows; supersedes part of 0032 | Accepted |
| [0050](0050-a-stopped-session-speaks-when-asked.md) | A session with no stream sleeps, and speaks once when asked; supersedes part of 0022 | Accepted |
| [0051](0051-rust-1-101.md) | Rust 1.101.0, for the engine the app ships too | Accepted |
| [0052](0052-one-partial-is-one-string.md) | A frame that is one partial is one string: a harmonic shows its note | Accepted |
| [0053](0053-a-common-period-is-remembered.md) | While two strings ring, a multiple of their common period is no note without its fundamental | Accepted |
