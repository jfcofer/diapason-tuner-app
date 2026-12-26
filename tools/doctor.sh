#!/usr/bin/env bash
# Verify every pinned version in tools/versions.env before you waste an hour.
#
# This is the most valuable script in the repo. Its job is to fail LOUDLY, with the fix command in
# the error text, on the handful of mismatches that otherwise surface as an incomprehensible
# Gradle, Xcode or linker error forty minutes into a build.
#
#   tools/doctor.sh                  every section - what a developer machine needs
#   tools/doctor.sh flutter frb      only these sections - what one CI job installed
#
# Sections: flutter java rust rust-tools frb android repo-tools dev. Each CI job runs doctor on exactly the
# toolchain it set up, so every job proves its own versions match tools/versions.env.
#
# Exit 0 = every check passed. Exit 1 = at least one hard failure (or an unknown section).

set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
# shellcheck disable=SC1091
source tools/versions.env
# shellcheck source=tools/jvm.sh
source tools/jvm.sh

SECTIONS=(flutter java rust rust-tools frb android repo-tools dev)
for arg in "$@"; do
    [[ " ${SECTIONS[*]} " == *" $arg "* ]] || { echo "doctor: unknown section '$arg' (have: ${SECTIONS[*]})" >&2; exit 1; }
done
REQUESTED=("$@")
# No arguments means every section.
want() { [[ ${#REQUESTED[@]} -eq 0 || " ${REQUESTED[*]} " == *" $1 "* ]]; }

if [[ -t 1 ]]; then
    RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; DIM=$'\033[2m'; BOLD=$'\033[1m'; OFF=$'\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; DIM=''; BOLD=''; OFF=''
fi

FAILURES=0
WARNINGS=0

pass() { printf '  %s✓%s %-34s %s%s%s\n' "$GREEN" "$OFF" "$1" "$DIM" "${2:-}" "$OFF"; }
warn() { printf '  %s!%s %-34s %s\n' "$YELLOW" "$OFF" "$1" "$2"; WARNINGS=$((WARNINGS + 1)); }
fail() {
    printf '  %s✗%s %-34s %s%s%s\n' "$RED" "$OFF" "$1" "$BOLD" "$2" "$OFF"
    [[ -n "${3:-}" ]] && printf '      %sfix:%s %s\n' "$DIM" "$OFF" "$3"
    FAILURES=$((FAILURES + 1))
}
section() { printf '\n%s%s%s\n' "$BOLD" "$1" "$OFF"; }
# Tools print their versions in different shapes; take the first semver from either stream.
semver_of() { "$@" 2>&1 | grep -oP '[0-9]+\.[0-9]+\.[0-9]+' | head -1; }

# ── Flutter / Dart ────────────────────────────────────────────────────────────
if want flutter; then
section "Flutter / Dart"

if ! command -v flutter >/dev/null 2>&1; then
    fail "flutter" "not on PATH" "install Flutter $FLUTTER_VERSION, or: fvm install && fvm use"
else
    # Not simply the first line: Flutter can print a notice above its version (T-037).
    actual="$(flutter --version 2>/dev/null | sed -n 's/^Flutter \([0-9][^ ]*\).*/\1/p' | head -1)"
    if [[ "$actual" == "$FLUTTER_VERSION" ]]; then
        pass "flutter" "$actual"
    else
        fail "flutter" "have ${actual:-unknown}, need $FLUTTER_VERSION" \
             "fvm install $FLUTTER_VERSION && fvm use $FLUTTER_VERSION"
    fi
fi

# .fvmrc must agree with versions.env, or the two pins have silently diverged.
if [[ -f .fvmrc ]]; then
    fvmrc="$(grep -oP '"flutter"\s*:\s*"\K[^"]+' .fvmrc 2>/dev/null)"
    if [[ "$fvmrc" == "$FLUTTER_VERSION" ]]; then
        pass ".fvmrc agrees with versions.env" "$fvmrc"
    else
        fail ".fvmrc" "says $fvmrc, versions.env says $FLUTTER_VERSION" \
             "make them match - versions.env is the source of truth"
    fi
else
    fail ".fvmrc" "missing" "echo '{\"flutter\": \"$FLUTTER_VERSION\"}' > .fvmrc"
fi

if command -v dart >/dev/null 2>&1; then
    actual="$(dart --version 2>&1 | grep -oP 'version: \K[0-9]+\.[0-9]+\.[0-9]+')"
    if [[ "$actual" == "$DART_VERSION" ]]; then
        pass "dart" "$actual"
    else
        fail "dart" "have $actual, need $DART_VERSION" "comes with Flutter $FLUTTER_VERSION"
    fi
else
    fail "dart" "not on PATH" "install Flutter $FLUTTER_VERSION"
fi

# Melos and patrol_cli run as `dart run` from the workspace dev_dependencies, so the lockfile is
# the pin - no global install to drift. patrol and its CLI must agree, so both are checked
# (docs/adr/0026).
check_locked() { # package, pinned version, pubspec that declares it
    local locked
    locked="$(awk -v p="  $1:" '$0==p{f=1} f&&/version:/{gsub(/"/,"",$2); print $2; exit}' \
        pubspec.lock 2>/dev/null)"
    if [[ "$locked" == "$2" ]]; then
        pass "$1 (pubspec.lock)" "$locked"
    else
        fail "$1 (pubspec.lock)" "locked ${locked:-nothing}, pinned $2" \
             "set $1 to $2 in $3, then: dart pub get"
    fi
}
check_locked melos "$MELOS_VERSION" pubspec.yaml
check_locked patrol "$PATROL_VERSION" apps/diapason/pubspec.yaml
check_locked patrol_cli "$PATROL_CLI_VERSION" apps/diapason/pubspec.yaml
fi

# ── Java ──────────────────────────────────────────────────────────────────────
# The JDK that matters is the one *Flutter* hands to Gradle, which is not necessarily the one on
# PATH. Flutter prefers, in order: its own jdk-dir config, then Android Studio's bundled JBR, then
# JAVA_HOME. Android Studio currently bundles JBR 25, which is exactly the version that breaks.
if want java; then
section "Java (the JDK Gradle will actually use)"

java_bin=''; java_src=''
IFS=$'\t' read -r java_bin java_src < <(find_jdk)

jdk_fix="flutter config --jdk-dir=\"\$HOME/.sdkman/candidates/java/$JAVA_SDKMAN_ID\""
if [[ -z "$java_bin" ]]; then
    fail "java" "no JDK found" "sdk install java $JAVA_SDKMAN_ID && $jdk_fix"
else
    major="$("$java_bin" -version 2>&1 | head -1 | grep -oP '"\K[0-9]+')"
    if [[ "$major" == "$JAVA_MAJOR" ]]; then
        pass "java $major (via $java_src)" "$java_bin"
    elif [[ "$major" -ge 25 ]] 2>/dev/null; then
        fail "java" "JDK $major via $java_src - Flutter Android builds FAIL on JDK 25+" \
             "flutter/flutter#187223. sdk install java $JAVA_SDKMAN_ID && $jdk_fix"
    else
        fail "java" "JDK $major via $java_src, need $JAVA_MAJOR" \
             "sdk install java $JAVA_SDKMAN_ID && $jdk_fix"
    fi
fi
fi

# ── Rust ──────────────────────────────────────────────────────────────────────
if want rust; then
section "Rust"

if ! command -v rustc >/dev/null 2>&1; then
    fail "rustc" "not on PATH" "https://rustup.rs"
else
    # rust-toolchain.toml selects the compiler, so check it agrees with the pin, then check rustc.
    channel="$(grep -oP '^\s*channel\s*=\s*"\K[^"]+' rust-toolchain.toml 2>/dev/null)"
    if [[ "$channel" == "$RUST_VERSION" ]]; then
        pass "rust-toolchain.toml channel" "$channel"
    else
        fail "rust-toolchain.toml channel" "says ${channel:-nothing}, versions.env says $RUST_VERSION" \
             "make them match - versions.env is the source of truth"
    fi
    actual="$(rustc --version | awk '{print $2}')"
    if [[ "$actual" == "$RUST_VERSION" ]]; then
        pass "rustc" "$actual"
    else
        fail "rustc" "have $actual, need $RUST_VERSION" "rustup toolchain install"
    fi

    installed="$(rustup target list --installed 2>/dev/null)"
    missing=()
    while read -r target; do
        [[ -z "$target" ]] && continue
        grep -qx "$target" <<<"$installed" || missing+=("$target")
    done < <(grep -oP '^\s*"\K[a-z0-9_]+-[a-z0-9_-]+(?=")' rust-toolchain.toml 2>/dev/null)

    if [[ ${#missing[@]} -eq 0 ]]; then
        pass "cross-compile targets" "$(grep -c . <<<"$installed") installed"
    else
        fail "cross-compile targets" "missing: ${missing[*]}" "rustup target add ${missing[*]}"
    fi
fi
fi

# The test and supply-chain tools. Not cargo-ndk: cargokit drives the NDK linker itself.
if want rust-tools; then
section "Rust tools"
for tool in cargo-nextest cargo-deny; do
    if command -v "$tool" >/dev/null 2>&1; then
        pass "$tool" "$(semver_of cargo "${tool#cargo-}" --version)"
    else
        fail "$tool" "not installed" "cargo install $tool --locked"
    fi
done
fi

# ── flutter_rust_bridge: the three-way version check ──────────────────────────
# The codegen binary, the Rust crate and the Dart package must be the same version. Any two of
# them agreeing is not enough - that is precisely how this fails in practice.
if want frb; then
section "flutter_rust_bridge (three-way version match)"

frb_codegen=""
if command -v flutter_rust_bridge_codegen >/dev/null 2>&1; then
    frb_codegen="$(flutter_rust_bridge_codegen --version 2>/dev/null | grep -oP '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
fi
# Tolerate the caret/tilde/equals prefixes Cargo allows: "=2.13.0", "^2.13.0", "2.13.0", and
# the { version = "..." } table form.
frb_rust="$(grep -oP '^\s*flutter_rust_bridge\s*=\s*(\{[^}]*version\s*=\s*)?"[=^~]?\K[0-9]+\.[0-9]+\.[0-9]+' Cargo.toml 2>/dev/null | head -1)"
frb_dart="$(grep -oP '^\s*flutter_rust_bridge:\s*\^?\K[0-9]+\.[0-9]+\.[0-9]+' packages/audio_engine/pubspec.yaml 2>/dev/null | head -1)"

if [[ -z "$frb_codegen" ]]; then
    fail "frb codegen binary" "not installed" \
         "cargo install flutter_rust_bridge_codegen --version $FRB_VERSION --locked"
elif [[ "$frb_codegen" != "$FRB_VERSION" ]]; then
    fail "frb codegen binary" "have $frb_codegen, pinned $FRB_VERSION" \
         "cargo install flutter_rust_bridge_codegen --version $FRB_VERSION --locked --force"
else
    pass "frb codegen binary" "$frb_codegen"
fi

# Before the scaffold exists these files are absent. Warn rather than fail, so doctor is usable
# during T-001 itself - but never let a file that EXISTS disagree with the pin.
check_frb_pin() {
    local label="$1" have="$2" file="$3"
    if [[ -z "$have" ]]; then
        if [[ -f "$file" ]]; then
            fail "$label" "no flutter_rust_bridge dependency in $file" "add flutter_rust_bridge $FRB_VERSION"
        else
            warn "$label" "$file not created yet (T-001 scaffold)"
        fi
    elif [[ "$have" != "$FRB_VERSION" ]]; then
        fail "$label" "$file says $have, pinned $FRB_VERSION" "set it to $FRB_VERSION"
    else
        pass "$label" "$have"
    fi
}
check_frb_pin "frb Rust crate"   "$frb_rust" "Cargo.toml"
check_frb_pin "frb Dart package" "$frb_dart" "packages/audio_engine/pubspec.yaml"
fi

# ── Android SDK ───────────────────────────────────────────────────────────────
if want android; then
section "Android SDK"

sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
if [[ ! -d "$sdk" ]]; then
    fail "Android SDK" "not found at $sdk" "set ANDROID_HOME, or install via Android Studio"
else
    pass "Android SDK" "$sdk"

    if [[ -d "$sdk/platforms/android-$ANDROID_COMPILE_SDK" ]]; then
        pass "platform android-$ANDROID_COMPILE_SDK" "present"
    else
        fail "platform android-$ANDROID_COMPILE_SDK" "not installed" \
             "sdkmanager \"platforms;android-$ANDROID_COMPILE_SDK\""
    fi

    if [[ -d "$sdk/ndk/$ANDROID_NDK_VERSION" ]]; then
        pass "NDK $ANDROID_NDK_VERSION" "16 KB page alignment by default"
    else
        fail "NDK $ANDROID_NDK_VERSION" "not installed (have: $(cd "$sdk/ndk" 2>/dev/null && printf '%s ' *))" \
             "sdkmanager \"ndk;$ANDROID_NDK_VERSION\""
    fi
fi

fi

# ── Android build tools, written in four Gradle files ─────────────────────────
if want android; then
# Gradle resolves its plugins before it can read a file of ours, so the versions are written out in each.
gradle_pin() { # LABEL PINNED FILE PATTERN
    local have
    have="$(grep -oP "$4" "$3" 2>/dev/null | paste -sd' ')"
    if [[ "$have" == "$2" ]]; then
        pass "$1" "$have"
    else
        fail "$1" "$3 says ${have:-nothing}, pinned $2" "set it to $2 there; tools/versions.env is the source of truth"
    fi
}
app=apps/diapason/android
gradle_pin "AGP (app)" "$AGP_VERSION" $app/settings.gradle.kts '"com\.android\.application"\) version "\K[^"]+'
gradle_pin "Kotlin (app)" "$KOTLIN_VERSION" $app/settings.gradle.kts '"org\.jetbrains\.kotlin\.android"\) version "\K[^"]+'
gradle_pin "Gradle wrapper" "$GRADLE_VERSION" $app/gradle/wrapper/gradle-wrapper.properties 'gradle-\K[0-9.]+(?=-)'
gradle_pin "AGP (core_platform)" "$AGP_VERSION" packages/core_platform/android/build.gradle.kts 'build:gradle:\K[^"]+'
gradle_pin "Kotlin (core_platform)" "$KOTLIN_VERSION" packages/core_platform/android/build.gradle.kts 'kotlinVersion = "\K[^"]+'
gradle_pin "AGP (audio_engine)" "$AGP_VERSION" packages/audio_engine/android/build.gradle "build:gradle:\\K[^']+"
fi

# ── Tools the repo's own checks need ──────────────────────────────────────────
if want repo-tools; then
section "Repo check tools"

if ! command -v actionlint >/dev/null 2>&1; then
    fail "actionlint" "not on PATH" "see docs/DEVELOPMENT.md §2"
elif [[ "$(semver_of actionlint --version)" != "$ACTIONLINT_VERSION" ]]; then
    fail "actionlint" "have $(semver_of actionlint --version), need $ACTIONLINT_VERSION" \
         "https://github.com/rhysd/actionlint/releases/tag/v$ACTIONLINT_VERSION"
else
    pass "actionlint" "$ACTIONLINT_VERSION"
fi
if ! command -v shellcheck >/dev/null 2>&1; then
    fail "shellcheck" "not on PATH" "see docs/DEVELOPMENT.md §2"
elif [[ "$(semver_of shellcheck --version)" != "$SHELLCHECK_VERSION" ]]; then
    fail "shellcheck" "have $(semver_of shellcheck --version), need $SHELLCHECK_VERSION" \
         "https://github.com/koalaman/shellcheck/releases/tag/v$SHELLCHECK_VERSION"
else
    pass "shellcheck" "$SHELLCHECK_VERSION"
fi
# tools/bench-compare.sh reads Criterion's JSON estimates with it (T-003a).
if command -v jq >/dev/null 2>&1; then
    pass "jq" "$(semver_of jq --version)"
else
    fail "jq" "not on PATH" "see docs/DEVELOPMENT.md §2"
fi
# `just ios-project` generates the Xcode project; it needs CocoaPods' xcodeproj gem, not Xcode.
xcodeproj_fix="gem install --user-install xcodeproj -v $XCODEPROJ_VERSION"
if ! xcodeproj="$(ruby -e "gem 'xcodeproj', '$XCODEPROJ_VERSION'; require 'xcodeproj'; print Xcodeproj::VERSION" 2>/dev/null)"; then
    fail "xcodeproj gem" "$XCODEPROJ_VERSION not installed" "$xcodeproj_fix"
else
    pass "xcodeproj gem" "$xcodeproj"
fi
# The Kotlin formatter is a jar in the user cache (tools/ktfmt.sh); the pin includes its checksum.
ktfmt_path="$(ktfmt_jar)"
if [[ ! -f "$ktfmt_path" ]]; then
    fail "ktfmt" "$KTFMT_VERSION not installed" "just install-ktfmt"
elif [[ "$(sha256_of "$ktfmt_path")" != "$KTFMT_SHA256" ]]; then
    fail "ktfmt" "$KTFMT_VERSION jar does not match the pinned checksum" \
         "rm \"$ktfmt_path\" && just install-ktfmt"
else
    pass "ktfmt" "$KTFMT_VERSION"
fi
fi

# ── Developer machine only ────────────────────────────────────────────────────
if want dev; then
section "Developer machine"

if command -v lefthook >/dev/null 2>&1; then
    pass "lefthook" "$(semver_of lefthook --version)"
else
    fail "lefthook" "not on PATH" "see docs/DEVELOPMENT.md §2"
fi
fi

# ── Verdict ───────────────────────────────────────────────────────────────────
printf '\n'
if [[ $FAILURES -gt 0 ]]; then
    printf '%s✗ %d check(s) failed%s' "$RED" "$FAILURES" "$OFF"
    [[ $WARNINGS -gt 0 ]] && printf ', %d warning(s)' "$WARNINGS"
    printf '\n  Fix the above before building. Versions are pinned in tools/versions.env,\n'
    printf '  explained in docs/DEVELOPMENT.md §1, and changing one is its own ADR.\n\n'
    exit 1
fi

printf '%s✓ toolchain matches tools/versions.env%s' "$GREEN" "$OFF"
[[ $WARNINGS -gt 0 ]] && printf ' (%d warning(s) - expected while T-001 is in progress)' "$WARNINGS"
printf '\n\n'
exit 0
