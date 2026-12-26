#!/usr/bin/env bash
# The one place that decides which Android device a script talks to (T-040).
#
#   source tools/android-device.sh; use_android_device || exit 1     exports ANDROID_SERIAL
#   tools/android-device.sh                                          prints the serial (`just run`)
#   tools/android-device.sh --self-test                              proves each rule on a stub adb
#
# adb refuses to choose when it sees two devices, and says the same "more than one" for one phone seen
# twice: on its cable and over Wi-Fi. Every script used to report either as "no device". Here:
#   - ANDROID_SERIAL wins, if that device is ready;
#   - one phone attached twice is one device, and the cable wins: it is faster and does not drop;
#   - a phone on Wi-Fi that adb lost track of is connected to again, at its last address: adb 37.0.1 stops
#     seeing one that is still there and still announcing itself;
#   - anything else that is not exactly one ready device fails, naming what is attached and what to do.

# How SERIAL is attached: cable, wifi or emulator. Wi-Fi debugging names a device by its mDNS service, or
# by address and port when it was connected by hand.
android_transport() { # SERIAL
    case "$1" in
        emulator-*) echo emulator ;;
        *._adb-tls-connect._tcp | *:[0-9]*) echo wifi ;;
        *) echo cable ;;
    esac
}

# What the device runs on: AC, USB, Wireless, Dock, or battery.
android_power() {
    local source
    source="$(adb shell dumpsys battery | tr -d '\r' | sed -n 's/^ *\([A-Za-z]*\) powered: true$/\1/p' | head -1)"
    echo "${source:-battery}"
}

# Where the phone last answered over Wi-Fi, as address:port. The port changes when its switch is turned off.
last_address() { printf '%s\n' "${XDG_CACHE_HOME:-$HOME/.cache}/diapason/phone-address"; }

remember_address() { # SERIAL
    local address="$1"
    [[ "$(android_transport "$1")" == wifi ]] || return 0
    if [[ "$1" == *._adb-tls-connect._tcp ]]; then
        address="$(adb mdns services 2>/dev/null | tr -d '\r' \
            | awk -F'\t' -v name="${1%%._adb-tls-connect._tcp}" '$1 == name { print $3; exit }')"
    fi
    [[ -n "$address" ]] || return 0
    mkdir -p "$(dirname "$(last_address)")" && printf '%s\n' "$address" >"$(last_address)"
}

# Export ANDROID_SERIAL, or say on stderr why there is nothing to export and return 1.
use_android_device() {
    if [[ -z "${ANDROID_SERIAL:-}" && -s "$(last_address)" && -z "$(attached)" ]]; then
        timeout 5 adb connect "$(<"$(last_address)")" >/dev/null 2>&1
    fi
    pick_android_device || return 1
    remember_address "$ANDROID_SERIAL"
    return 0
}

# What adb lists: a serial, a tab and a state on each line. A serial can hold spaces
# ("adb-… (2)._adb-tls-connect._tcp"), so the tab is the separator.
attached() { adb devices 2>/dev/null | tail -n +2 | tr -d '\r' | grep -v '^$'; }

pick_android_device() {
    local serial state hardware chosen='' listed='' wanted="${ANDROID_SERIAL:-}"
    local -A by_phone=()
    while IFS=$'\t' read -r serial state; do
        [[ -n "$state" ]] || continue
        listed+="    $serial ($(android_transport "$serial"), $state)"$'\n'
        [[ -z "$wanted" || "$serial" == "$wanted" ]] || continue
        [[ "$state" == device ]] || continue
        # Emulators of one image share a hardware serial, so theirs is the name adb gives them.
        hardware="$serial"
        if [[ "$serial" != emulator-* ]]; then
            hardware="$(ANDROID_SERIAL="$serial" adb shell getprop ro.serialno </dev/null 2>/dev/null | tr -d '\r')"
        fi
        hardware="${hardware:-$serial}"
        if [[ -z "${by_phone[$hardware]:-}" || "$(android_transport "$serial")" == cable ]]; then
            by_phone[$hardware]="$serial"
        fi
    done < <(attached)

    if [[ ${#by_phone[@]} -eq 1 ]]; then
        for chosen in "${by_phone[@]}"; do :; done
        export ANDROID_SERIAL="$chosen"
        return 0
    fi
    {
        if [[ ${#by_phone[@]} -gt 1 ]]; then
            echo "✗ ${#by_phone[@]} Android devices are ready: set ANDROID_SERIAL to one of them"
        elif [[ -n "$wanted" ]]; then
            echo "✗ ANDROID_SERIAL is $wanted, which is not ready"
        elif [[ "$listed" == *", unauthorized)"* ]]; then
            echo "✗ the Android device has not authorised this computer: unlock it and accept the prompt"
        elif [[ "$listed" == *", offline)"* ]]; then
            echo "✗ the Android device is offline: turn its Wi-Fi debugging, or its cable, off and on again"
        else
            echo "✗ no Android device is ready: attach a cable, or turn on Wi-Fi debugging (just phone pair, once)"
        fi
        printf '%s' "$listed"
    } >&2
    return 1
}

self_test() {
    local work failed=0
    work="$(mktemp -d)"
    # shellcheck disable=SC2064 # the path as it is now
    trap "rm -r -- '$work'" RETURN
    # `adb devices` prints $STUB; `adb shell getprop ro.serialno` maps a serial to its phone.
    cat >"$work/adb" <<'STUB'
#!/usr/bin/env bash
here="$(dirname "$0")"
case "$1" in
    devices) printf 'List of devices attached\n%b\n' "$STUB"; [[ ! -f "$here/up" ]] || cat "$here/up"; exit ;;
    connect) [[ "$2" == 10.0.0.9:4000 ]] && printf '%s\tdevice\n' "$2" >"$here/up"; exit ;;
    mdns) printf 'List of discovered mdns services\nadb-PHONE1-aBc\t_adb-tls-connect._tcp\t10.0.0.9:4000\n'; exit ;;
esac
case "$ANDROID_SERIAL" in *PHONE1*) echo PHONE1 ;; *PHONE2*) echo PHONE2 ;; esac
STUB
    chmod +x "$work/adb"
    # NAME ATTACHED WANTED EXPECTED: the serial chosen, or a part of the message it fails with.
    expect() {
        local got
        got="$(PATH="$work:$PATH" XDG_CACHE_HOME="$work/cache" STUB="$2" ANDROID_SERIAL="$3" bash "${BASH_SOURCE[0]}" 2>&1)"
        if [[ "$got" == "$4" || ("$got" == ✗* && "$got" == *"$4"*) ]]; then
            echo "  ✓ $1"
        else
            echo "  ✗ $1: expected '$4', got '$got'"
            failed=1
        fi
    }
    local cable='PHONE1' wifi='adb-PHONE1-aBc._adb-tls-connect._tcp' other='adb-PHONE2-xYz (2)._adb-tls-connect._tcp'
    echo "android-device self-test"
    expect "nothing attached, ever"              ''                                    ''       'no Android device is ready'
    expect "one phone on Wi-Fi"                  "$wifi\tdevice"                       ''       "$wifi"
    expect "a serial with a space in it"         "$other\tdevice"                      ''       "$other"
    expect "one phone twice: the cable wins"     "$wifi\tdevice\n$cable\tdevice"       ''       "$cable"
    expect "whichever is listed first"           "$cable\tdevice\n$wifi\tdevice"       ''       "$cable"
    expect "two phones"                          "$cable\tdevice\n$other\tdevice"      ''       '2 Android devices are ready'
    expect "two emulators of one image"          'emulator-5554\tdevice\nemulator-5556\tdevice' '' '2 Android devices are ready'
    expect "ANDROID_SERIAL decides"              "$cable\tdevice\n$other\tdevice"      "$other" "$other"
    expect "ANDROID_SERIAL is not attached"      "$cable\tdevice"                      GONE     'ANDROID_SERIAL is GONE'
    expect "not authorised"                      "$cable\tunauthorized"                ''       'has not authorised'
    expect "offline"                             "$wifi\toffline"                      ''       'is offline'
    expect "an offline twin does not count"      "$wifi\toffline\n$cable\tdevice"      ''       "$cable"
    expect "lost, and found at its last address" ''                                    ''       '10.0.0.9:4000'
    printf '10.0.0.1:1\n' >"$work/cache/diapason/phone-address"; rm -- "$work/up"
    expect "not there any more"                  ''                                    ''       'no Android device is ready'
    return "$failed"
}

# Run, not sourced.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -uo pipefail
    case "${1:-}" in
        --self-test) self_test ;;
        '') use_android_device && printf '%s\n' "$ANDROID_SERIAL" ;;
        *) echo "usage: tools/android-device.sh [--self-test]" >&2; exit 1 ;;
    esac
fi
