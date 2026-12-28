#!/usr/bin/env bash
# Measures on an emulator what the app costs while nobody uses it, and how fast it starts. See
# docs/device-tests.md.
#
#   MODE=release scripts/ci/android-devices.sh build <play|full> lib/main.dart
#   scripts/ci/android-devices.sh start <version of the API>
#   scripts/ci/android-quiet.sh <play|full>
#
# The table is in build/devices/quiet/quiet.md.
set -euo pipefail
# Its functions, without doing anything yet.
. "$(dirname "$0")/android-devices.sh" true

if [ "${2:-}" != once ]; then
  scripts/ci/android-quiet.sh "$1" once && exit
  # The emulator crashes now and then while an app draws.
  adb get-state > /dev/null 2>&1 && exit 1
  boot
  exec scripts/ci/android-quiet.sh "$1" once
fi

export MODE=release
edition=$1
results=$out/quiet
rm -rf "$results"
mkdir -p "$results"

dart run test/devices/companion.dart > "$out/companion.log" 2>&1 &
companion=$!
trap 'kill $companion' EXIT

# Only root sees what a program of somebody else has done.
adb root
adb wait-for-device
adb uninstall "$app" > /dev/null 2>&1 || true
prepare "$edition" light
adb forward tcp:9120 tcp:9120
# The statistics of the battery count nothing while a cable charges the phone.
adb shell dumpsys battery unplug

# steps <journey> <chapters>
steps() {
  COMPANION=http://10.0.2.2:8812/ walk "$1" "$results" "android,phone,$edition" "$2"
}

# watch <seconds until all is calm> <seconds> <name>
watch() {
  sleep "$1"
  dart run test/devices/quiet.dart watch "$results" "$2" "$3"
}

steps app "first start,answer"
# The cursor of the composer blinks for ten seconds.
watch 15 120 "An open chat"
adb shell am start -a android.intent.action.VIEW -d flutterclaw://chats > /dev/null
watch 10 120 "The list of chats"
steps quiet "a long answer"
watch 0 30 "An answer is being written"
steps quiet enough
# After half a minute with nothing to do the app lets go of what it holds.
watch 45 180 "The app was left"
steps app gateway
adb shell input keyevent HOME
watch 45 180 "Left, but reachable from the network"
adb shell input keyevent SLEEP
adb shell dumpsys deviceidle force-idle
watch 30 180 "The same while the phone sleeps"
adb shell dumpsys deviceidle unforce
adb shell input keyevent WAKEUP
adb shell wm dismiss-keyguard
dart run test/devices/quiet.dart start "$results"

result=0
dart run test/devices/quiet.dart report "$results" || result=1
[ -z "${GITHUB_STEP_SUMMARY:-}" ] || cat "$results/quiet.md" >> "$GITHUB_STEP_SUMMARY"
exit $result
