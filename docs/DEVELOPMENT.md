# Development setup

This document owns **toolchain versions and the local loop**. Versions here are the contract; a
change to any of them is its own task and its own ADR (`AGENTS.md` §8).

## 1. Pinned versions

**`tools/versions.env` is the source of truth.** It is shell-sourceable, `just doctor` enforces it,
and CI reads the same file. This table explains *why* each pin is what it is; when the two disagree,
`versions.env` wins and this table is the bug. Changing a pin is its own task and its own ADR
(`AGENTS.md` §8).

| Tool | Version | Why this version |
|---|---|---|
| Flutter | 3.50.4 stable (Dart 3.14.4) | Stable on 2026-12-21 (`adr/0045`). Its Material is the `material_ui` package: `package:flutter/material.dart` is deprecated |
| Rust | 1.101.0, edition 2024 | Exact pin, not `stable` (`adr/0015`). `rust-toolchain.toml` carries it with the components and all six cross-compile targets |
| flutter_rust_bridge | 2.13.0 | Codegen binary, Rust crate and Dart package must match **exactly** — see below |
| Java | **21** (`21.0.12+1.1-tem`) | AGP is validated on 17 / partially 21. Flutter Android builds **fail on JDK 25** ([flutter#187223](https://github.com/flutter/flutter/issues/187223)) |
| Android NDK | r30 (`30.0.16138531`) | r28+ aligns shared libraries to 16 KB **by default**, so the old manual linker flag is no longer load-bearing |
| AGP, Gradle, Kotlin | 9.3.1, 9.5.0, 2.4.20 | Flutter 3.50's own template. Each Gradle file spells its versions out, and `doctor` holds them to the pins |
| Android compile/target SDK | 36 · min 28 | targetSdk 36 required for Play submissions from 2026-08-31. min 28: first API with AAudio input presets (`adr/0019`) |
| iOS deployment target | 15.0 | Flutter's own iOS minimum since 3.47 |
| Xcode | the `macos-26` runner image default (**not pinned**) | `.github/workflows/ci.yml`; iOS is built only on CI (see §2) |
| Melos | 8.11.1 | Workspace dev_dependency, run as `dart run melos`; `pubspec.lock` is the pin. No `melos.yaml` (`adr/0006`) |
| patrol + patrol_cli | 4.12.0 + 4.10.0, together | Device tests (`adr/0026`). Dev dependencies of `apps/diapason`; `pubspec.lock` is the pin. Run only through `tools/patrol.sh` |
| shellcheck | 0.11.0 | Its checks change between releases, so an unpinned one passed here and failed on CI (`T-036`) |
| ktfmt | 0.64, pinned by SHA-256 | Kotlin formatter, kotlinlang style (`adr/0023`). A jar in the user cache, run on the JDK above |

Two failure modes are worth calling out because they cost hours and produce misleading errors:

**flutter_rust_bridge drift.** The codegen binary, the Rust crate and the Dart package are three
separate installs of the same version. Any two agreeing is not enough. `just doctor` checks all
three against `FRB_VERSION` and refuses to proceed on a mismatch.

**The JDK Gradle actually uses** is not necessarily the one on your `PATH`. Flutter prefers its own
`jdk-dir` setting, then Android Studio's bundled JBR, then `JAVA_HOME` — and Android Studio
currently bundles JBR 25, which is the version that breaks. `just doctor` resolves the JDK the same
way Flutter does and reports which source it came from.

## 2. Prerequisites

```bash
# Flutter, pinned via fvm (.fvmrc). A system Flutter already at the pinned version is fine —
# doctor checks the *active* version, not how you got it.
dart pub global activate fvm && fvm install && fvm use

# Java 21. Do NOT make it your global default if you need 25 elsewhere; point Flutter at it:
sdk install java 21.0.12+1.1-tem
flutter config --jdk-dir="$HOME/.sdkman/candidates/java/21.0.12+1.1-tem"

# Rust: the exact toolchain, components and targets rust-toolchain.toml names (adr/0015)
rustup toolchain install

# Tooling. FRB is pinned deliberately — `cargo install` without --version installs latest and
# silently desynchronises you from the Rust and Dart sides. cargokit drives the NDK for app builds;
# only `just test-android-device` needs cargo-ndk 4, not pinned until T-004.
cargo install cargo-nextest cargo-deny --locked
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked

# Melos needs no install: it is a workspace dev_dependency, run as `dart run melos`, pinned by
# pubspec.lock. `dart pub global activate` puts fvm in ~/.pub-cache/bin — add that to PATH.

# Binary releases into a directory on your PATH (no package manager, no sudo):
#   lefthook    https://github.com/evilmartians/lefthook/releases
#   actionlint  https://github.com/rhysd/actionlint/releases     (just lint-ci)
#   shellcheck  https://github.com/koalaman/shellcheck/releases  (just lint-ci)
#   jq          https://github.com/jqlang/jq/releases            (just bench)

# The iOS project is generated, not edited in Xcode (just ios-project). Needs Ruby and:
gem install --user-install xcodeproj

# The Kotlin formatter: a checksum-verified jar into ~/.cache/diapason (`just setup` runs this).
just install-ktfmt
```

Then `just doctor`, which is the only authority on whether the above worked.

**macOS is required to build or run the iOS target.** Android and all Rust work run on any host,
and so does *editing* the iOS project: `just ios-project` regenerates its flavours, schemes and
Podfile from `tools/ios/configure_project.rb`. On a Linux-only machine the `build-ios` CI job on a
macOS runner is your sole iOS validation — treat a red macOS job as a red build, not as someone
else's problem. iOS is post-1.0: if keeping it green would take iOS-only work, `adr/0035` says what
happens instead.

## 3. The loop

```bash
just doctor     # verifies every version in §1 before you waste an hour
just setup      # workspace resolve + codegen + pre-commit hooks
just run        # the dev flavour, on the attached Android device
just verify     # what CI runs. Run it before you think you are done
```

Fast inner loops, for when `verify` is too slow to iterate against:

```bash
just test-rust dsp::pitch     # nextest filter
just test-dart feature_tuner  # one package
just bench pitch              # criterion, one group
just goldens-update           # fetch the goldens CI drew for this branch (adr/0048)
```

Rust changes require a rebuild of the native library, so hot reload does not pick them up: `just run`
again. Dart-only changes hot reload normally. This asymmetry is the main friction of the stack —
keep engine iterations in `cargo test` where they are milliseconds, not in the app.

**The phone across the room.** A cable is too short to play an instrument next to, so the phone works over Wi-Fi,
and every recipe that talks to it takes either (`tools/android-device.sh`):

```bash
just phone pair     # once per computer: it asks for the code the phone shows
just phone          # how it is attached, its battery, the flavours installed
just phone notes    # each note the dev flavour heard, shown and saved, also what it heard out of reach
```

- **On the phone:** Developer options > Wireless debugging, on the same Wi-Fi as the computer. The pairing lasts. The
  switch may not: if `just phone` finds nothing after a restart or a change of network, turn it on again. Android 17
  reconnects by itself; the Redmi has 16. If only the computer lost it, the next recipe finds it at its last address.
- **Pair, never `adb tcpip`:** that leaves the phone open on port 5555 to whatever network it joins.
- **With the cable in as well** the phone is listed twice, and the cable is used.
- **`just run` ends when the phone leaves the network;** the app installed goes on, and `just phone notes` catches up.

## 4. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Android build dies with "unsupported class version" or a native-access error | Gradle got JDK 25 | `just doctor` names the JDK and its source; `flutter config --jdk-dir=<jdk21>` |
| `Failed to lookup symbol` at startup | Native lib not rebuilt or not bundled | `just clean-native && just run` |
| FRB "generated code is out of date" | Codegen/runtime mismatch or stale bindings | `just doctor` then `just gen` |
| Android build fails after NDK bump | 16 KB alignment lost | NDK r28+ aligns by default; on r27 or below `-Wl,-z,max-page-size=16384` must reach the **Rust** link step, not just Gradle. Verify on the `.so`, never assume |
| iOS build: missing arch on simulator | `aarch64-apple-ios-sim` target absent | `rustup target add aarch64-apple-ios-sim` |
| Goldens fail only on your machine | Goldens are pinned to the CI runner (`adr/0016`, `adr/0048`) | Never commit what `--update-goldens` draws locally |
| Tuner reads wrong on one Android device | Input preset fell back | Check the preset field in the snapshot; see `PLATFORM_AUDIO.md` §2 |
| Metronome drifts | Something is using a wall clock | `AUDIO_ENGINE.md` §5 — the scheduling test should have caught it; add the case |

## 5. Conventions for local work

Never commit with hooks disabled. Never leave a `TODO` without a task ID (`// TODO(T-042):`).
Never check in `.env`, keystores, `*.p8`, `*.p12`, or provisioning profiles — `.gitignore` covers
them and `lefthook` scans for them, but the check is a safety net, not permission to be careless.

## 6. Traps a session would otherwise re-discover

- **A clean checkout has no `*.g.dart` or `*.g.kt`** (Pigeon). Run `just deps` first. A tree that
  has them hides this, so test CI-shaped changes in a fresh clone.
- **`doctor` uses GNU grep `-P`** (not macOS). **`flutter build ipa` needs a team**: `build-ios-unsigned`.
  **JDK 25 breaks Flutter Android** (flutter#187223): Flutter uses JDK 21 via `--jdk-dir`.
- **A cold release build can exhaust this 14 GB host** (fat LTO for every ABI; cargokit ignores
  `--target-platform`): main checkout only, `CARGO_BUILD_JOBS=4`, nothing else running.
- **`cargo fmt` reformats FRB's generated file**, so `just gen` formats (cargokit is not ours).
  **A `clippy.toml` edit keeps clippy's cache:** `touch` a source file. **Compiling a crate is not
  linking it:** verify on the shipped binary.
- **HyperOS (the Redmi) wants a tap on every install, over USB or Wi-Fi**, even with "USB debugging (Security
  settings)" on (it is). Unanswered: `INSTALL_FAILED_USER_RESTRICTED`, which the runner names.
- **Run patrol only through `tools/patrol.sh`:** bare, it edits `~/.bashrc`, hangs on Chrome,
  sends Google Analytics, and fails offline on a pub.dev update check.
- **`uiautomator dump` fails while the tuner listens** (30 Hz redraws): `rm` the old XML first,
  or use `screencap`. **A patrol run uninstalls the app**, and its APK is the test bundle.
- **`check-drift` diffs the index, `ios-project-check` HEAD:** stage regenerated output first.
  **`dsp`'s clippy list is the RT list, tests too:** no `println!`, `prop_assert!`, `Vec::push`.
  **`just bench` needs a quiet host** (parallel agents: +20 %, just after `verify`: +68 %); even
  idle, 2 of 4 runs failed one µs-scale entry at 10 %. `dsp` tests take ~50 s in a debug build.
