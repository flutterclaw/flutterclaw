#!/usr/bin/env bash
# Runs the app on simulators, walks through the journeys of test/devices and
# takes pictures. See docs/device-tests.md.
#
#   scripts/ci/ios-devices.sh build <entry point>
#   scripts/ci/ios-devices.sh tour <light|dark|text|ipad>...
#   scripts/ci/ios-devices.sh app
#
# Everything it finds goes to build/devices.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/build/devices
mkdir -p "$out"

xcode() {
  xcodebuild "$@" -workspace ios/Runner.xcworkspace -scheme Runner \
    -configuration Debug -derivedDataPath build/ios-derived
}

build() {
  flutter build ios --simulator --debug --no-codesign --no-pub --config-only -t "$1"
  # All errors at once, because every run takes minutes.
  if ! xcode build-for-testing -IDEBuildingContinueBuildingAfterErrors=YES \
    -destination "generic/platform=iOS Simulator" ARCHS=arm64 > "$out/build.log" 2>&1; then
    grep -E "error:|\*\* " "$out/build.log" | sort -u | head -200
    exit 1
  fi
  grep -E "warning:" "$out/build.log" | grep -E "/(ios/(Runner|FlutterClaw|Intents)|packages/fc_)" |
    sort -u | head -50 || true
  du -sh build/ios-derived/Build/Products/Debug-iphonesimulator/Runner.app
}

# device <part of the name of a device type>: a new simulator with the newest
# system, or that in RUNTIME, such as "iOS 18". Prints its identifier.
device() {
  local type runtime id
  type=$(xcrun simctl list devicetypes | grep -F "$1" | tail -1 | sed -E 's/.*\((com[^)]*)\).*/\1/')
  runtime=$(xcrun simctl list runtimes | grep -F "${RUNTIME:-iOS }" | grep -v unavailable | tail -1 | grep -oE 'com\.apple\S+')
  id=$(xcrun simctl create "$1 $RANDOM" "$type" "$runtime")
  xcrun simctl bootstatus "$id" -b >&2
  # The lesson about swiping would cover the keyboard.
  xcrun simctl spawn "$id" defaults write com.apple.keyboard.preferences \
    DidShowContinuousPathIntroduction -bool true
  xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged \
    --batteryLevel 100 --cellularBars 4 --wifiBars 3
  echo "$id"
}

# walk <simulator> <journey> <name of the pictures> <traits> [chapters]
walk() {
  local pictures=$out/$3 film= failed=0
  mkdir -p "$pictures"
  if [ -n "${FILM:-}" ]; then
    xcrun simctl io "$1" recordVideo --codec h264 --force "$pictures/film.mp4" 2> /dev/null &
    film=$!
  fi
  (
    export TEST_RUNNER_JOURNEY=$PWD/test/devices/$2.journey
    export TEST_RUNNER_JOURNEY_OUTPUT=$pictures
    export TEST_RUNNER_JOURNEY_TRAITS=$4
    export TEST_RUNNER_JOURNEY_COMPANION=http://127.0.0.1:8812/
    [ -z "${5:-}" ] || export TEST_RUNNER_JOURNEY_CHAPTERS=$5
    xcode test-without-building -destination "id=$1" \
      -only-testing:RunnerUITests/JourneyUITests
  ) > "$pictures/xcodebuild.log" 2>&1 || failed=1
  [ -z "$film" ] || { kill -INT "$film" && wait "$film"; } || true
  # What a recording leaves behind that did not end well.
  rm -f "$pictures"/film.mp4.sb-*
  cat "$pictures/journey.log" || tail -50 "$pictures/xcodebuild.log"
  return $failed
}

# Each look gets a simulator that has seen nothing.
tour() {
  local id failed=0 look
  for look in "$@"; do
    id=$(device "$([ "$look" = ipad ] && echo "${IPAD:-iPad Pro 11-inch (M5)}" || echo "${IPHONE:-iPhone 17 Pro} (")")
    case $look in
      dark) xcrun simctl ui "$id" appearance dark ;;
      text) xcrun simctl ui "$id" content_size extra-extra-extra-large ;;
    esac
    walk "$id" tour "ios-$look" "ios $([ "$look" = ipad ] && echo tablet || echo phone)" || failed=1
    if [ "$look" = text ]; then
      xcrun simctl ui "$id" content_size accessibility-extra-large
      walk "$id" tour ios-accessibility-text "ios phone" \
        "chats,answer,permission,composer,settings" || failed=1
    fi
    if [ "$look" = ipad ]; then
      # A sheet beside the sidebar, which the system and Flutter dim together.
      xcrun simctl ui "$id" appearance dark
      walk "$id" tour ios-ipad-dark "ios tablet" model || failed=1
    fi
    xcrun simctl shutdown "$id"
  done
  return $failed
}

# The app as it is, with everything around it played by the companion.
app() {
  local failed=0 journey
  for journey in moving app; do
    real "$journey" && continue
    if is_ill "$journey"; then
      echo "The simulator did not answer any more, which says nothing about the app: once more with a new one"
      mv "$out/$journey" "$out/$journey-ill"
      real "$journey" && continue
    fi
    failed=1
  done
  return $failed
}

# is_ill <journey>: whether the simulator itself broke down on the way.
is_ill() {
  grep -E "Failed to get (screenshot|launch progress)|Timed out while (requesting screenshot|enabling automation mode)|Lost connection to testmanagerd" \
    "$out/$1/xcodebuild.log"
}

# real <journey>: from the first start on, on a simulator that has seen nothing.
real() {
  local id log companion failed=0 system=$out/$1-system.log
  dart run test/devices/companion.dart > "$out/$1-companion.log" 2>&1 &
  companion=$!
  id=$(device "iPhone 17 (")
  [ "$1" != moving ] || bring_old_home "$id"
  xcrun simctl spawn "$id" log stream --style compact \
    --predicate 'process == "Runner" OR eventMessage CONTAINS "ai.flutterclaw"' \
    > "$system" 2> /dev/null &
  log=$!
  walk "$id" "$1" "$1" "ios phone" || failed=1
  [ "$1" != app ] || quiet "$id" | tee "$out/quiet.txt" || true
  kill $log $companion || true
  # The next one needs its ports.
  wait $companion || true
  xcrun simctl shutdown "$id"
  if grep -n "test-key" "$system"; then
    echo "The key of the account is in the log of the system"
    failed=1
  fi
  # The app writes its own log there as well, with what nobody has caught.
  if grep -nE "Unhandled|app\.errors:|Fatal error|Terminating app" "$system" | head -20 | grep .; then
    failed=1
  fi
  return $failed
}

# quiet <simulator>: what the app costs while nobody uses it. A simulator runs it as a program of
# the Mac, which counts how often it wakes up.
quiet() {
  xcrun simctl launch "$1" ai.flutterclaw.flutterclaw
  sleep 20
  count "$1" "In front of a person who does nothing"
  xcrun simctl launch "$1" com.apple.Preferences
  # After half a minute with nothing to do the app lets go of what it holds.
  sleep 45
  count "$1" "Behind another app"
}

# count <simulator> <name>: before and after a minute.
count() {
  local pid
  pid=$(xcrun simctl spawn "$1" launchctl list | awk '/UIKitApplication:ai.flutterclaw.flutterclaw/ { print $1 }')
  echo "$2: time, context switches, wake-ups while idle"
  top -l 1 -pid "$pid" -stats time,csw,idlew | tail -1
  sleep 60
  top -l 1 -pid "$pid" -stats time,csw,idlew | tail -1
}

# The data of version 1, where version 1 kept it.
bring_old_home() {
  local data
  xcrun simctl install "$1" build/ios-derived/Build/Products/Debug-iphonesimulator/Runner.app
  data=$(xcrun simctl get_app_container "$1" ai.flutterclaw.flutterclaw data)
  dart run test/devices/old_home.dart "$data/Documents" http://127.0.0.1:8811/v1
}

"$@"
