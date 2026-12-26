#!/usr/bin/env bash
# The one way this repo runs patrol_cli (docs/adr/0026), so its traps are handled once:
#   - left alone, patrol_cli writes shell-completion setup into the user's ~/.bashrc or ~/.zshrc on
#     its first run; PATROL_NO_COMPLETION is its own switch for that;
#   - with more than one device attached (a desktop Chrome counts), it asks which one and, with no
#     terminal to answer, repeats the question forever; so the device is always named here;
#   - it sends usage analytics to Google Analytics unless PATROL_ANALYTICS_ENABLED=false, whatever
#     else is set (analytics.dart reads the variable, then its config, then defaults to on). This
#     project collects no telemetry and sends none from its tooling either (T-002d);
#   - before every command it asks pub.dev for a newer CLI, and fails when the host is offline. The
#     CLI is pinned, so the answer is never acted on; it skips the check only on CI, which it
#     detects from a CI variable, so one is set here (it also turns off its interactive prompts).
#
# The CLI is a dev dependency of apps/diapason, pinned by pubspec.lock (doctor checks it), so there
# is no global install to drift.
#
# Usage: tools/patrol.sh <patrol command> [args…]   e.g. tools/patrol.sh test --target …
#        The device is the one tools/android-device.sh picks.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=tools/android-device.sh
source tools/android-device.sh
cd apps/diapason

export PATROL_NO_COMPLETION=1
export PATROL_ANALYTICS_ENABLED=false
export CI="${CI:-true}"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-4}"

command="${1:?usage: tools/patrol.sh <patrol command> [args…]}"
shift

device=()
if [[ "$command" == test || "$command" == develop ]]; then
    use_android_device || exit 1
    device=(--device "$ANDROID_SERIAL")
fi

exec dart run patrol_cli:main "$command" "${device[@]}" "$@" </dev/null
