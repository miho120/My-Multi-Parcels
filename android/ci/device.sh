#!/usr/bin/env bash
# Run in a fresh AVD with an isolated data partition. No credentials or accounts.
set -euo pipefail
if [[ $(adb shell getprop ro.kernel.qemu | tr -d '\r') != 1 && $(adb shell getprop ro.boot.qemu | tr -d '\r') != 1 ]]; then
    echo "Use a fresh Android emulator. This script clears app data." >&2
    exit 1
fi
cd "$(dirname "$0")/../.."
pkg=pl.homelabs.multiparcels
artifacts="$PWD/build/qa"
mkdir -p "$artifacts"
trap 'adb logcat -d -b crash > "$artifacts/crash.txt" || true' EXIT
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb shell settings put system font_scale 1
adb shell cmd uimode night no
adb shell settings put global sysui_demo_allowed 1
adb shell am broadcast -a com.android.systemui.demo -e command enter
adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 0941
adb shell am broadcast -a com.android.systemui.demo -e command battery -e level 100 -e plugged false
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb install -r android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
run_tests() {
    local report="$1"
    shift
    adb shell am instrument -w "$@" "$pkg.test/androidx.test.runner.AndroidJUnitRunner" | tee "$artifacts/$report.txt"
    grep -Eq '^OK \([1-9][0-9]* tests?\)' "$artifacts/$report.txt"
}
resize() {
    adb shell am force-stop "$pkg"
    adb shell wm size "$1"
    adb shell wm density "$2"
    adb shell wm user-rotation lock "$3"
    sleep 3
}
gallery() {
    resize "$2" "$3" "$4"
    run_tests "$1" -e class "$pkg.StoreTest" -e gallery "$1"
    for locale in pl-PL en-US; do
        dir="$locale/$1"
        mkdir -p "build/raw/$dir"
        for shot in 01-list 02-detail 03-accounts 04-settings; do
            adb exec-out run-as "$pkg" cat "files/gallery/$dir/$shot.png" > "build/raw/$dir/$shot.png"
        done
    done
}
gallery phone 1080x1920 420 0
gallery tablet7 1080x1920 270 0
gallery tablet10 1080x1920 216 1
resize 1080x2160 420 0
adb shell pm clear "$pkg"
run_tests smoke -e notClass "$pkg.StoreTest"
