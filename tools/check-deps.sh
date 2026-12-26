#!/usr/bin/env bash
# Enforce the one-way dependency rule in AGENTS.md §5.
#
#     apps/diapason  ->  packages/feature_*  ->  packages/core_ui, core_domain, core_platform
#                                            ->  packages/audio_engine
#                                                    |
#     diapason_ffi -> session -> engine -> dsp          (dsp: no crate of ours, reviewed deps only)
#                             -> audio_io
#
# diapason_ffi lives in packages/audio_engine/rust, where cargokit builds it.
#
# These boundaries are the difference between a codebase that stays navigable and one that turns
# into a graph. They used to be enforced by review, which is to say not enforced. This runs in
# `just verify` and in CI.

set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

if [[ -t 1 ]]; then
    RED=$'\033[31m'; GREEN=$'\033[32m'; DIM=$'\033[2m'; BOLD=$'\033[1m'; OFF=$'\033[0m'
else
    RED=''; GREEN=''; DIM=''; BOLD=''; OFF=''
fi

VIOLATIONS=0

violation() {
    printf '  %s✗%s %s\n' "$RED" "$OFF" "$1"
    printf '      %s%s%s\n' "$DIM" "$2" "$OFF"
    VIOLATIONS=$((VIOLATIONS + 1))
}
ok() { printf '  %s✓%s %s\n' "$GREEN" "$OFF" "$1"; }

# Real Dart imports only: skip comments, doc comments and strings mentioning a package name.
#
# Only directories that exist are searched: grep exits 2 on a missing one, and under pipefail that
# status used to make `imports_of x | grep -q y` false even on a match - so a package without a
# test/ directory could import anything unreported. `|| true` because no matches is not an error.
# Searches lib and test, or only the subdirectories named after the package.
imports_of() {
    local package="$1" dirs=() d
    shift
    [[ $# -eq 0 ]] && set -- lib test
    for d in "$@"; do [[ -d "$package/$d" ]] && dirs+=("$package/$d"); done
    [[ ${#dirs[@]} -eq 0 ]] && return 0
    { grep -rhoP "^\s*(import|export)\s+'\K[^']+" "${dirs[@]}" || true; } | sort -u
}

# True if package $1 imports anything matching the regex $2. Captures the whole list first: a
# `grep -q` on a pipe can kill the writer with SIGPIPE, which pipefail reports as failure.
imports_match() {
    local list
    list="$(imports_of "$1")"
    grep -E "$2" >/dev/null <<<"$list"
}

printf '\n%sDependency direction (AGENTS.md §5)%s\n' "$BOLD" "$OFF"

# ── feature_* must never import each other ────────────────────────────────────
for dir in packages/feature_*; do
    [[ -d "$dir" ]] || continue
    self="$(basename "$dir")"
    for other_dir in packages/feature_*; do
        other="$(basename "$other_dir")"
        [[ "$self" == "$other" ]] && continue
        if imports_match "$dir" "^package:$other/"; then
            violation "$self imports $other" \
                "feature packages never import each other. Move the shared code down into core_*."
        fi
    done
done
[[ $VIOLATIONS -eq 0 ]] && ok "no feature_* imports another feature_*"

# ── core_domain is pure Dart ──────────────────────────────────────────────────
# What package $1 must not import: Flutter anywhere, and dart:io in what ships. Its tests may read a
# fixture, as adr/0007 and docs/TESTING.md require of the note table; they still run under `dart test`
# (owner, 2026-11-01, T-003d).
impure_imports() {
    { imports_of "$1"; imports_of "$1" lib | sed 's/^dart:io$/dart:io (in lib)/'; } \
        | grep -E '^(package:flutter/|package:flutter_|package:(material|cupertino)_ui/|dart:ui$|dart:io \(in lib\)$)' | sort -u
}
# The exception is narrow, so prove it stays narrow on a planted package, or it could widen unseen.
planted="$(mktemp -d)"
mkdir -p "$planted/lib" "$planted/test"
printf "import 'dart:io';\n" >"$planted/lib/a.dart"
printf "import 'dart:io';\nimport 'package:flutter/widgets.dart';\nimport 'package:material_ui/material_ui.dart';\n" >"$planted/test/a.dart"
if [[ "$(impure_imports "$planted")" != $'dart:io (in lib)\npackage:flutter/widgets.dart\npackage:material_ui/material_ui.dart' ]]; then
    violation "the core_domain purity check no longer tells what ships from its tests" \
        "Fix impure_imports in tools/check-deps.sh."
fi
printf "import 'dart:math';\n" >"$planted/lib/a.dart"
printf "import 'dart:io';\n" >"$planted/test/a.dart"
if [[ -n "$(impure_imports "$planted")" ]]; then
    violation "the core_domain purity check rejects dart:io in a test" \
        "Fix impure_imports in tools/check-deps.sh."
fi
rm -r -- "$planted"
before=$VIOLATIONS
while read -r import; do
    [[ -z "$import" ]] && continue
    violation "core_domain imports $import" \
        "core_domain is pure Dart: no Flutter, no plugins, and no I/O in lib. It must run under \`dart test\`."
done < <(impure_imports packages/core_domain)
[[ $VIOLATIONS -eq $before ]] && ok "core_domain is pure Dart"

# ── core_ui owns no state management and no platform access ───────────────────
before=$VIOLATIONS
while read -r import; do
    case "$import" in
        package:riverpod*|package:flutter_riverpod*)
            violation "core_ui imports $import" \
                "core_ui takes its data as arguments so it stays golden-testable. State lives in feature_*."
            ;;
        # Its tests may read a doc, as core_domain's may read a fixture (AGENTS.md §5 speaks of widgets).
        "dart:io (in lib)")
            violation "core_ui imports $import" \
                "core_ui must not touch the platform directly; inject a core_platform interface."
            ;;
    esac
done < <(imports_of packages/core_ui; imports_of packages/core_ui lib | sed -n 's/^dart:io$/dart:io (in lib)/p')
[[ $VIOLATIONS -eq $before ]] && ok "core_ui has no Riverpod and no direct platform access"

# ── colours and typefaces live in core_ui ─────────────────────────────────────
# A colour or a font named anywhere else is a second design system (docs/DESIGN_SYSTEM.md §1).
raw_style='\b(Color(\.from(ARGB|RGBO))?\((0x|[0-9])|Colors\.|CupertinoColors\.|fontFamily:)'
styled_by_hand() { grep -rnP "$raw_style" --include='*.dart' --exclude='*.g.dart' "$@" 2>/dev/null; }
planted="$(mktemp -d)"
printf '%s\n' 'const a = Color(0xFF000000);' 'final b = Colors.red;' "const c = TextStyle(fontFamily: 'X');" \
    'final d = context.colors.brass;' 'final e = Color.lerp(a, b, 1);' >"$planted/a.dart"
if [[ "$(styled_by_hand "$planted" | wc -l)" -ne 3 ]]; then
    violation "the raw-style pattern no longer tells a token from a colour" "Fix raw_style in tools/check-deps.sh."
fi
rm -r -- "$planted"
before=$VIOLATIONS
while read -r hit; do
    [[ -z "$hit" ]] && continue
    violation "a colour or a typeface outside core_ui: $hit" "Take it from DiapasonColors or the theme, or add a token."
done < <(styled_by_hand packages/feature_*/lib apps/*/lib)
[[ $VIOLATIONS -eq $before ]] && ok "every colour and typeface comes from core_ui"

# ── nothing may depend on the app shell ───────────────────────────────────────
before=$VIOLATIONS
for dir in packages/*; do
    [[ -d "$dir/lib" ]] || continue
    if imports_match "$dir" "^package:diapason/"; then
        violation "$(basename "$dir") imports the app shell" \
            "A package that depends on apps/diapason is a design error - invert it."
    fi
done
[[ $VIOLATIONS -eq $before ]] && ok "nothing depends on apps/diapason"

# ── core_* must not reach sideways into feature_* ─────────────────────────────
before=$VIOLATIONS
for dir in packages/core_* packages/audio_engine; do
    [[ -d "$dir/lib" ]] || continue
    if imports_match "$dir" "^package:feature_"; then
        violation "$(basename "$dir") imports a feature package" \
            "Dependencies point down, never up."
    fi
done
[[ $VIOLATIONS -eq $before ]] && ok "no core_* or audio_engine imports a feature_*"

# ── audio_engine and core_platform are siblings: neither imports the other ─────
# Device capabilities cross between them as a core_domain value, wired in the app (adr/0024).
before=$VIOLATIONS
if imports_match packages/audio_engine "^package:core_platform/"; then
    violation "audio_engine imports core_platform" \
        "Pass what the engine needs as a core_domain value; the app wires the two together."
fi
if imports_match packages/core_platform "^package:audio_engine/"; then
    violation "core_platform imports audio_engine" \
        "The platform layer knows nothing of the engine; the app wires the two together."
fi
[[ $VIOLATIONS -eq $before ]] && ok "audio_engine and core_platform do not import each other"

# ── Rust: dsp depends on nothing but reviewed pure computation ────────────────
printf '\n%sRust crate boundaries%s\n' "$BOLD" "$OFF"

# Each name here is a decision, not a convenience: pure computation with no I/O, no platform code
# and no threads of its own, whose per-call path can be held to the real-time rules (AGENTS.md §6).
#   realfft   the NSDF's FFT plans (docs/AUDIO_ENGINE.md §3, T-003a); allocation-free per call when
#             given scratch, which dsp/tests/no_alloc.rs proves.
DSP_ALLOWED_DEPS=(realfft)

# Cargo's own reading of the manifest, not a regex over it: every spelling counts (`foo = …`,
# `[dependencies.foo]`, hyphens and digits in names, `[target.'cfg(…)'.dependencies]`). Direct
# normal dependencies only, target-specific ones included; dev- and build-dependencies never link
# into the shipped crate. Fails closed: if cargo or jq cannot answer, that is a violation.
if ! metadata="$(cargo metadata --format-version 1 --no-deps 2>/dev/null)"; then
    dsp_deps="<cargo-metadata-failed>"
elif ! dsp_deps="$(jq -r '
        .packages | map(select(.name == "diapason_dsp"))
        | if length == 1 then .[0] else error("diapason_dsp not found") end
        | [.dependencies[] | select(.kind == null) | .name] | unique | .[]' <<<"$metadata" 2>/dev/null)"; then
    dsp_deps="<jq-failed>"
fi
dsp_unreviewed=""
for dep in $dsp_deps; do
    for allowed in "${DSP_ALLOWED_DEPS[@]}"; do [[ "$dep" == "$allowed" ]] && continue 2; done
    dsp_unreviewed="$dsp_unreviewed$dep "
done
if [[ -n "$dsp_unreviewed" ]]; then
    violation "dsp has direct dependencies: $dsp_unreviewed" \
        "rust/crates/dsp is pure computation and depends on nothing but ${DSP_ALLOWED_DEPS[*]} - especially not audio_io."
else
    ok "dsp depends on nothing but reviewed pure computation (${DSP_ALLOWED_DEPS[*]})"
fi

if grep -q "diapason_audio_io" rust/crates/dsp/Cargo.toml 2>/dev/null; then
    violation "dsp depends on audio_io" "dsp must stay testable offline with fixture buffers."
fi

# The workspace crates a manifest depends on, in any [dependencies] table (target-specific ones
# included, dev-dependencies not), one per line.
first_party_deps() {
    awk '/^\[/ { deps = ($0 ~ /dependencies\]$/ && $0 !~ /dev-dependencies/) }
         deps && match($0, /^[[:space:]]*diapason_[a-z_]+/) {
             name = substr($0, RSTART, RLENGTH); gsub(/[[:space:]]/, "", name); print name
         }' "$1" | sort -u
}

# Fail unless every workspace crate $1 depends on is in the allowed list that follows.
only_depends_on() {
    local manifest="$1" crate="$2"; shift 2
    local dep allowed
    for dep in $(first_party_deps "$manifest"); do
        for allowed in "$@"; do [[ "$dep" == "$allowed" ]] && continue 2; done
        violation "$crate depends on $dep" "$crate may depend only on: $*. See docs/adr/0022."
    done
}

# ── Rust: the session sits between ffi and the engine (adr/0022) ─────────────
before=$VIOLATIONS
only_depends_on rust/crates/session/Cargo.toml session diapason_engine diapason_audio_io
for crate in dsp engine audio_io; do
    # Captured first, as in imports_match: a `grep -q` on a pipe could hide a match under pipefail.
    deps="$(first_party_deps "rust/crates/$crate/Cargo.toml")"
    if grep -qx diapason_session <<<"$deps"; then
        violation "$crate depends on session" "session sits above $crate, never beneath it."
    fi
done
[[ $VIOLATIONS -eq $before ]] && ok "session depends only on engine and audio_io, and nothing below it on session"

# ── Rust: ffi contains no logic ───────────────────────────────────────────────
# A proxy, not a proof: the FFI crate is type mapping over `session`, so it has no business
# depending on any other workspace crate or growing modules beyond the api surface.
before=$VIOLATIONS
only_depends_on packages/audio_engine/rust/Cargo.toml diapason_ffi diapason_session
[[ $VIOLATIONS -eq $before ]] && ok "ffi reaches Rust only through session"

printf '\n'
if [[ $VIOLATIONS -gt 0 ]]; then
    printf '%s✗ %d dependency-direction violation(s)%s\n\n' "$RED" "$VIOLATIONS" "$OFF"
    exit 1
fi
printf '%s✓ layer boundaries hold%s\n\n' "$GREEN" "$OFF"
