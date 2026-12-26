#!/usr/bin/env bash
# The phone, from across the room: its cable is too short to play an instrument next to (T-040).
#
#   tools/phone.sh status           how it is attached, its battery, and the flavours installed
#   tools/phone.sh pair             pair this computer with it over Wi-Fi, once. In a terminal of your own
#   tools/phone.sh notes [--once]   the notes the dev flavour heard (`StageLog`), shown and saved. It goes
#                                   on through a dropped connection; --once takes what there is and ends
#
# Notes go to DIAPASON_NOTES_DIR, by default ~/.local/share/diapason/notes/<date>.txt: their name, cents
# and timing, never any sound. ANDROID_SERIAL picks the device. Setting up: docs/DEVELOPMENT.md §3.

set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
# shellcheck source=tools/android-device.sh
source tools/android-device.sh

LOW_BATTERY=20
# The Redmi keeps 256 KiB of app log: a day later, the notes of an evening were gone (T-040).
LOG_BUFFER=8M

status() {
    use_android_device || return 1
    local level power flavours
    level="$(adb shell dumpsys battery | tr -d '\r' | sed -n 's/^ *level: //p')"
    power="$(android_power)"
    flavours="$(adb shell pm list packages dev.jfcofer.diapason | tr -d '\r' | sed 's/^package://' | paste -sd' ')"
    echo "$(adb shell getprop ro.product.model | tr -d '\r'), Android $(adb shell getprop ro.build.version.release | tr -d '\r')"
    echo "  attached by  $(android_transport "$ANDROID_SERIAL") ($ANDROID_SERIAL)"
    echo "  battery      $level %, on $power"
    echo "  installed    ${flavours:-no flavour of the app}"
    if [[ "$level" -lt $LOW_BATTERY ]]; then
        echo "⚠ under $LOW_BATTERY %: charge it before a device run"
    fi
}

pair() {
    if [[ ! -t 0 ]]; then
        echo "✗ pairing asks for a code: run 'just phone pair' in a terminal of your own" >&2
        return 1
    fi
    echo "On the phone: Settings > Developer options > Wireless debugging. Turn it on, and allow this network."
    echo "Then tap 'Pair device with pairing code'. Phone and computer must be on the same Wi-Fi."
    local address
    read -r -p "The IP address and port in that dialog (192.168.1.3:41234): " address
    adb pair "$address" || return 1
    # adb connects by itself to a phone it has paired with, once it sees it on the network.
    local _
    for _ in {1..10}; do
        use_android_device 2>/dev/null && break
        sleep 1
    done
    status
}

notes() {
    local chosen="${ANDROID_SERIAL:-}"
    use_android_device || return 1
    local file line stamp='' last='' follow=1
    [[ "${1:-}" == --once ]] && follow=0
    file="${DIAPASON_NOTES_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/diapason/notes}/$(date +%F).txt"
    mkdir -p "$(dirname "$file")" || return 1
    # Set until the phone restarts. What it heard while out of reach waits in there.
    adb logcat -b main -G "$LOG_BUFFER" >/dev/null 2>&1 || echo "⚠ the phone kept its small log buffer" >&2
    echo "Saving to $file" >&2
    while true; do
        local -a from=()
        [[ -n "$stamp" ]] && from=(-T "$stamp")
        [[ $follow -eq 0 ]] && from+=(-d)
        while IFS= read -r line; do
            line="${line%$'\r'}"
            # -T is inclusive, and a second run of this script sees the same buffer again.
            [[ "$line" == *stages:* && "$line" != "$last" ]] || continue
            last="$line"
            stamp="${line:0:18}"
            grep -qxF -- "$line" "$file" 2>/dev/null || printf '%s\n' "$line" >>"$file"
            printf '%s\n' "$line"
        done < <(adb logcat -b main -v time "${from[@]}" -s flutter:I 2>/dev/null)
        [[ $follow -eq 1 ]] || return 0
        echo "… the phone is out of reach; waiting for it" >&2
        # It may come back under another name, its address, so it is looked for anew.
        [[ -n "$chosen" ]] || unset ANDROID_SERIAL
        until use_android_device 2>/dev/null; do sleep 3; done
    done
}

case "${1:-status}" in
    status) status ;;
    pair) pair ;;
    notes) notes "${2:-}" ;;
    *) echo "usage: tools/phone.sh status | pair | notes [--once]" >&2; exit 1 ;;
esac
