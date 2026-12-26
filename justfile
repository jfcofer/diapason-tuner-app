# Diapasón — the single command surface for humans, agents and CI.
#
# Rule: if CI runs it, it is a recipe here. If an agent needs to repeat it, it is a recipe here.
# A [T-###] tag names the task that introduced a recipe. [T-0xx, M#] marks one whose script does not
# exist yet: it is a placeholder for that milestone and fails if run.

set shell := ["bash", "-uc"]

# Our Dart sources: tracked files minus cargokit's vendored `build_tool`, which is third-party code
# with its own pubspec and language version. Formatting it is not ours to do, and in a clean
# checkout (no `.dart_tool` inside it) the formatter cannot even parse it.
dart_files := "git ls-files -z '*.dart' ':!:packages/audio_engine/cargokit/**'"

default:
    @just --list

# ── Environment ───────────────────────────────────────────────────────────────

# Verify every pinned version in tools/versions.env. Run this first, always. With no arguments it
# checks everything; CI jobs name only the sections they installed, e.g. `just doctor flutter frb`.
doctor *sections:
    @tools/doctor.sh {{sections}}

# Prove doctor actually fails. Runs in a temp dir; never touches the working tree.
doctor-selftest *sections:
    @tools/doctor-selftest.sh {{sections}}

# Clean clone → ready to work.
# install-ktfmt first: doctor fails while the jar is missing, and installing needs only curl.
setup: install-ktfmt doctor
    fvm install
    dart pub get                           # pub workspace resolves every member
    cargo fetch
    lefthook install
    just gen

# The pinned Kotlin formatter, checksum-verified, into the user cache (adr/0023).
install-ktfmt:
    @tools/ktfmt.sh install                # [T-011]

# What a fresh checkout needs before Dart can be analysed, tested or built: resolve the workspace
# and run Dart codegen. Riverpod's *.g.dart are generated, not committed (AGENTS.md §8), so without
# this the analyzer sees undefined providers. Every CI job that touches Dart starts here. It takes the
# lockfile as it is, or fails: CI once ran green on other packages than the lockfile names (adr/0045).
# After editing a pubspec, `flutter pub get` first.
deps:
    flutter pub get --enforce-lockfile
    just gen-dart

# ── Code generation ───────────────────────────────────────────────────────────

# Formatting is part of generation, deliberately. FRB and rustfmt disagree about import ordering
# in frb_generated.rs, and that file is checked in (docs/REPO_LAYOUT.md). Without the format step
# `just check-drift` would oscillate forever: generate, reformat, diff, repeat.
gen: gen-frb gen-dart gen-fmt

gen-fmt:
    cargo fmt --all
    {{dart_files}} | xargs -0 dart format

gen-frb:
    flutter_rust_bridge_codegen generate

gen-dart:
    # build_runner must run inside each package that has a generator; running it at the workspace
    # root writes nothing. (--delete-conflicting-outputs was removed in current build_runner.)
    # melos is a workspace dev_dependency, so `dart run` uses the locked version - no global install.
    dart run melos exec --depends-on=build_runner -- dart run build_runner build
    # Pigeon's typed platform channels (docs/adr/0024): each package's pigeons/*.dart, run from
    # that package, since the output paths in each file are relative to it. Not committed.
    for f in packages/*/pigeons/*.dart; do (cd "${f%%/pigeons/*}" && dart run pigeon --input "pigeons/${f##*/}") || exit 1; done
    # flutter gen-l10n     # [T-0xx] re-enable when content strings land; the locale-aware app
    #                      # *label* lives in native strings.xml / InfoPlist.strings, not here.

# ── The gate ──────────────────────────────────────────────────────────────────

# The gate. Must be green before any work is called done. CI also runs what needs a runner or a PR:
# goldens, the two app builds, check-android-release and pr-check (docs/CI_RELEASE.md §1). Every CI
# job runs recipes, never a command of its own.
verify: doctor-selftest fmt-check lint test fixtures-check deny doc-rust check-drift check-deps docs-check pr-check-selftest android-device-selftest lint-ci ios-project-check

fmt-check: fmt-check-dart fmt-check-rust fmt-check-kotlin

fmt-check-dart:
    {{dart_files}} | xargs -0 dart format --output=none --set-exit-if-changed

fmt-check-rust:
    cargo fmt --all -- --check

fmt-check-kotlin:
    @tools/ktfmt.sh check                  # [T-011] our .kt only; generated and Gradle files excluded

fix:
    {{dart_files}} | xargs -0 dart format
    cargo fmt --all
    dart fix --apply
    tools/ktfmt.sh format                  # last: it needs the jar, the others need nothing

lint: lint-dart lint-rust

# riverpod_lint is a first-party analyzer plugin (docs/adr/0014), so `analyze` reports it.
lint-dart:
    flutter analyze --fatal-infos

lint-rust: && lint-rust-android
    cargo clippy --workspace --all-targets -- -D warnings

# Advisories, licences, bans, sources - configured in deny.toml.
deny:
    cargo deny check

# Public items must be documented (AGENTS.md §7); a broken intra-doc link is an error.
doc-rust:
    RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps

# CI configuration and shell scripts are code: lint them like code. actionlint also runs
# shellcheck over every workflow `run:` block.
lint-ci:
    actionlint
    shellcheck tools/*.sh

test: test-rust test-dart

test-rust filter="":
    cargo nextest run --workspace {{filter}}
    # nextest cannot run doctests, and AGENTS.md §7 counts them as tests. Skipped when filtering,
    # because a nextest filter expression is not a doctest filter.
    {{ if filter == "" { "cargo test --workspace --doc" } else { "true" } }}

test-dart package="":
    @tools/test-dart.sh "{{package}}"      # [T-001] melos-scoped, or all packages if empty

# Compare the painted UI with its committed images. Only the pinned CI runner's word counts (adr/0048).
goldens:
    @tools/goldens.sh check                # [T-032]

# The images CI drew for this branch's last commit, to look at and commit.
goldens-update:
    @tools/goldens.sh update               # [T-032]

# Regenerating must produce no diff. Scoped to the paths `gen` writes: a bare `git diff` here
# reports every uncommitted edit as "codegen drift", which is a lie with a confusing fix attached.
check-drift: gen
    @git diff --exit-code -- '**/frb_generated*.dart' '**/frb_generated.rs'         'packages/*/lib/src/rust/**'         || (echo "Generated code is out of date. Run: just gen" && exit 1)

# Every recorded fixture matches its manifest: hash, header, licence evidence, size caps (adr/0030).
fixtures-check:
    cargo xtask fixtures check             # [T-003e]

# Enforces the one-way dependency rule in AGENTS.md §5.
check-deps:
    @tools/check-deps.sh                   # [T-001]

# Link check, line budgets, ADR index consistency.
docs-check:
    @tools/docs-check.sh                   # [T-001]

# The session protocol (AGENTS.md §2) on a branch's diff. CI runs it on every pull request; `base`
# is a revision, `branch` the PR's head (CI checks out a merge commit, so it cannot be inferred).
pr-check base="origin/main" branch="":
    @tools/pr-check.sh {{base}} {{branch}}   # [T-019]

# Proves the device rules on a stub adb: one phone on two transports, two phones, none.
android-device-selftest:
    @tools/android-device.sh --self-test   # [T-040]

# Proves each pr-check rule still fails on a planted branch.
pr-check-selftest:
    @tools/pr-check.sh --self-test         # [T-019]

# ── Running ───────────────────────────────────────────────────────────────────

# `flutter run -d` matches a device id or name, not a platform, so `android` is resolved to the serial
# tools/android-device.sh picks, over a cable or Wi-Fi. Anything else passes through.
# Flags pass through: `--profile` gives the AOT build the callback budget is about (AUDIO_ENGINE §1).
run platform="android" flavor="dev" *flags="":
    device="$(if [[ {{platform}} == android ]]; then tools/android-device.sh; else echo {{platform}}; fi)" \
        && cd apps/diapason && flutter run -d "$device" \
        --flavor {{flavor}} --target lib/main_{{flavor}}.dart \
        --dart-define-from-file=flavors/{{flavor}}.json {{flags}}

# How the phone is attached and charged; `pair` it over Wi-Fi, once; or the `notes` the dev flavour heard.
phone *args:
    @tools/phone.sh {{args}}               # [T-040] docs/DEVELOPMENT.md §3

# ── Device recordings ─────────────────────────────────────────────────────────

# One take through the tuner's stream on an attached device, pulled outside the repo. Fails on a long
# run of exact zeros or on audio the stream reports lost (T-026). Keeps every take: a repeated name
# gets a suffix.
capture name seconds="10":
    @tools/capture-android.sh take "{{name}}" "{{seconds}}"

# T-026's whole list, one take at a time, with a redo after each. Run it in a terminal of your own.
capture-session:
    @tools/capture-android.sh session

# A WAV through the shipped chain, frame by frame. home: low, mid or high. expected: a MIDI note.
replay file home="mid" *expected:
    @cargo run --quiet -p diapason_dsp --release --example replay -- "{{file}}" {{home}} {{expected}}

# ── Performance ───────────────────────────────────────────────────────────────

bench group="":
    cargo bench -p diapason_dsp {{group}}
    @tools/bench-compare.sh                # [T-001] fails on >10% regression vs baseline

# Runs every bench `runs` times on a quiet host and records each one's median of the runs; adopts
# only those runs' results.
bench-baseline runs="5":
    @tools/bench-compare.sh --save {{runs}}

# dsp's benches on an attached Android device, on all cores and each cluster, judged against
# AUDIO_ENGINE §1 on the slowest. `--save` records them; `--runs N` sets the repeats.
bench-android *args:
    @tools/bench-android.sh {{args}}       # [T-026]

size-report:
    cargo xtask size-report

# ── Release ───────────────────────────────────────────────────────────────────

build-android flavor="prod":
    cd apps/diapason && flutter build appbundle --flavor {{flavor}} \
        --target lib/main_{{flavor}}.dart --dart-define-from-file=flavors/{{flavor}}.json

# A signed, distributable IPA. Needs a development team and profiles (M7, docs/CI_RELEASE.md).
build-ios flavor="prod":
    cd apps/diapason && flutter build ipa --flavor {{flavor}} \
        --target lib/main_{{flavor}}.dart --dart-define-from-file=flavors/{{flavor}}.json

# A release-mode device build with signing off: everything compiled and linked, nothing to ship.
# This is what CI builds, because `build ipa` treats a team-less archive as a failure.
build-ios-unsigned flavor="prod":
    cd apps/diapason && flutter build ios --release --no-codesign --flavor {{flavor}} \
        --target lib/main_{{flavor}}.dart --dart-define-from-file=flavors/{{flavor}}.json

# Privacy manifest bundled, mic usage string, MinimumOSVersion, Rust engine actually linked.
check-ios-release:
    @tools/check-ios-release.sh

# The iOS flavour wiring (configurations, schemes, xcconfigs, Podfile, privacy manifest) is
# generated, never hand-edited - there is no Xcode on this project. Needs the `xcodeproj` gem.
ios-project:
    ruby tools/ios/configure_project.rb

# What tools/ios/configure_project.rb owns - and nothing else, so a hand edit to Info.plist or
# Swift is never misreported as generator drift with a fix that would not fix it.
ios_generated := "'apps/*/ios/Runner.xcodeproj' 'apps/*/ios/Flutter/*.xcconfig' 'apps/*/ios/Podfile'"

# CI: regenerating the iOS project must change nothing it owns, tracked or untracked.
ios-project-check: ios-project
    @test -z "$(git status --porcelain -- {{ios_generated}})" \
        || (git status --short -- {{ios_generated}}; echo "iOS project drifted. Run: just ios-project" && exit 1)

# `--release` measures callback timing instead; it has no allocation trap, so no canary.
# audio_io's conformance suite and allocation canary, and a minute of the whole session listening, on
# a connected Android device (T-002b, T-029).
test-android-device *args:
    @tools/test-android-device.sh {{args}}

# The device tests in apps/diapason/patrol_test/ on a connected Android device, through patrol: the
# engine contract with the microphone denied and allowed (T-002b, docs/TESTING.md §1, adr/0026),
# and the tuner's lifecycle rows (T-002d, docs/PLATFORM_AUDIO.md §5).
test-integration-android *args:
    @tools/test-integration-android.sh {{args}}

# What the OS says about the app's microphone on a connected Android device: open capture clients
# and recent recording events, timestamped (T-002d). Exit 3 while a client is open. Read-only adb.
mic-clients *args:
    @tools/mic-clients.sh {{args}}

# patrol_cli at its pin, with its traps handled (adr/0026). `just patrol test --target …`
patrol *args:
    @tools/patrol.sh {{args}}

# Run after an Android build, which writes the Gradle wrapper and local.properties. The JDK is the one Flutter
# builds with: left alone, gradlew takes the machine's.
# Compile the patrol test APK's Kotlin, so test code no CI device runs cannot rot (adr/0026).
build-android-tests:
    . tools/jvm.sh && IFS=$'\t' read -r java _ < <(find_jdk) && cd apps/diapason/android \
        && JAVA_HOME="${java%/bin/java}" ./gradlew --no-daemon :app:compileDevDebugAndroidTestKotlin \
        -Ptarget=lib/main_dev.dart   # the Kotlin compile waits on the Dart build of this entry point

# No NDK needed: nothing is linked, and rust-toolchain.toml installs the target.
# Clippy and rustdoc for the Android-only code, which no host build compiles.
lint-rust-android:
    cargo clippy --target aarch64-linux-android -p diapason_audio_io --all-targets \
        --features conformance -- -D warnings
    cargo clippy --target aarch64-linux-android -p diapason_session --all-targets -- -D warnings
    RUSTDOCFLAGS="-D warnings" cargo doc --target aarch64-linux-android -p diapason_audio_io \
        -p diapason_session --no-deps --features diapason_audio_io/conformance

# targetSdk 36, 16 KB page alignment, size budget. See docs/PLATFORM_AUDIO.md §2.
check-android-release:
    @tools/check-android-release.sh        # [T-001]

release-check: verify check-android-release
    @tools/release-check.sh                # [T-0xx, M7]

# ── Agent session protocol (AGENTS.md §2) ─────────────────────────────────────

session-start:
    @tools/session-start.sh                # [T-007] reading order, unmerged branches, open PRs, doctor

session-end:
    @tools/session-end.sh                  # [T-001] verifies STATE, task and journal were updated
    @just verify

# ── Maintenance ───────────────────────────────────────────────────────────────

clean:
    flutter clean
    cargo clean

clean-native:
    cargo clean -p diapason_ffi
    cd apps/diapason && flutter clean

rename name bundle_id:
    @tools/rename.sh "{{name}}" "{{bundle_id}}"   # [T-001]
