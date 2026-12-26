---
id: T-038
title: Move the toolchain to Flutter 3.50 and Dart 3.14
status: done
milestone: M2
owner: claude
created: 2026-12-24
---

## Goal

Flutter 3.50 with Dart 3.14 has been stable since 2026-11-11, and the pin is 3.47.1. The gap now costs something:
`very_good_analysis` 11.1 needs Dart 3.14, so `.github/dependabot.yml` ignores it (`T-037`). A pin moves in its own
task with its own ADR (`AGENTS.md` §8).

## Context

Read: `docs/adr/0011`, `docs/adr/0035` (what happens if a Flutter bump forces SwiftPM), `docs/adr/0016`,
`docs/DEVELOPMENT.md` §1 and §6, `tools/versions.env`, `T-017`, and the official 3.50 release notes.

- Reported, and to be confirmed from those notes: Android release builds now ignore routes, entrypoints and engine flags
  passed by external Intents, and CocoaPods' registry stops taking updates in December 2026.
- `versions.env`, `.fvmrc` and every `sdk:` constraint move together; `just doctor` enforces the first two.
- Use the newest 3.50 patch on the day, not 3.50.0. On 2026-12-24 that was 3.50.4, with Dart 3.14.4 (Flutter's `CHANGELOG.md`).
- **3.50 deprecates the bundled Material and Cupertino** in favour of `material_ui` and `cupertino_ui`, so this goes before `T-032`'s first
  painted widget. Also newer than their pins on 2026-12-24: patrol 4.12.0 with its CLI 4.10.0, melos 8.11.1 and Rust 1.101.0. Each is
  still its own decision.
- **Checked 2026-12-25 in Flutter's source at 3.50.4:** it refuses AGP under 9.1.1, Gradle under 9.3.1 and Kotlin under 2.4.10, and
  warns under 9.3.1, 9.5.0 and 2.4.20, its own template's versions. We have 9.1.0, 9.3.1 and 2.4.0. Its compile and target SDK stay 36.
- **The old Material import is `@Deprecated`,** so `lint-dart`'s `--fatal-infos` fails until the app moves to `material_ui`
  (`dart fix --apply --code=migrate_design_widgets`). go_router 18 has moved already, so today it does not recognise our `MaterialApp`.
- **The plan the owner approved on 2026-12-25:** AGP, Gradle and Kotlin become pins that `doctor` checks. `audio_engine`'s Gradle file reads
  its SDK levels from `versions.env`. A test proves the router builds Material pages. The `dart-minor` updates come in here. patrol and
  melos in commits of their own.
- **Two Dependabot ignores wait on this:** `very_good_analysis` from 11.1, and `build_runner` from 2.16.2, which needs
  analyzer 14 while 3.47's `flutter_test` holds `test` to an older one. *Unverified:* that 3.50's `flutter_test` allows it.

- **Dependabot already resolves for a newer Flutter than the pin.** Its pigeon PR merged a `pubspec.lock` with `test_api` 0.7.14,
  which 3.47's `flutter_test` cannot use. `flutter pub get` rewrote three packages in CI and the job stayed green. The lock was
  corrected in `T-036`'s PR; nothing stops the next one until the pin catches up. The next one is there already: the open `dart-minor` PR (2026-12-24, six
  updates, green) takes `test_api` to 0.7.14 again. Do not merge it before this task.

## Acceptance criteria

- [x] `just verify` passes; all six CI jobs green, `build-ios` included or handled as `adr/0035` says.
- [x] An ADR records the new pins and what the bump forced.
- [x] The `very_good_analysis` and `build_runner` ignores are gone from `.github/dependabot.yml`, and the new lints are met,
      not suppressed.
- [x] CI fails when `just deps` would change `pubspec.lock`.
- [x] `minSdk`, `targetSdk` and `compileSdk` are unchanged, or are their own task.
- [x] The app starts on the Redmi and `just test-integration-android` passes there.

## Out of scope

Rust, NDK and Java pins. `permission_handler` 13 (`T-018`). SwiftPM (`T-017`).

## Implementation notes

Decisions: `adr/0045`.

- **go_router's mismatch was live, not a risk:** on `main` the new router test got a `NoTransitionPage`.
- **melos and patrol moved too.** melos had to: 8.5.0 crashes under Dart 3.14. They share the toolchain's commit, not one each as planned.
- **`check-deps` would have let `core_domain` import `material_ui`,** since it knew only the SDK's paths. It is planted in its self-check now.
- **The six updates of the open `dart-minor` PR** came in here.
- **Found on the way:** adb 37.0.1 lost a phone that was still there and announcing itself. `tools/android-device.sh` remembers where it
  last answered (after `T-040`). `just build-android-tests` ran on the machine's JDK 25, not on the pinned 21.
- Warnings left, none of them ours to fix here: AGP's old variant API (cargokit), and patrol's Kotlin plugin.

## Verification performed

2026-12-25, Fedora 45 and the Redmi 23117RA68G, Android 16 (HyperOS), over Wi-Fi.

- **On the old imports** the router test fails, and passes after the move. Material's strings load in English and Spanish.
- **A `test_api` planted in the lockfile** makes `--enforce-lockfile` fail. `doctor-selftest` breaks each Gradle file in turn.
- **`just build-android prod`, `check-android-release`, `build-android-tests`:** pass. 50 of 60 MB, 16 KB-aligned, compile and target SDK 36.
- **`just test-integration-android`:** 5 of 5. HyperOS asks for the install tap over Wi-Fi as it does over USB: unanswered, one run failed
  with `INSTALL_FAILED_USER_RESTRICTED`, and the runner said so.
