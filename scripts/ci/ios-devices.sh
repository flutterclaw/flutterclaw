#!/usr/bin/env bash
# Runs the app on simulators, walks through the journeys of test/devices and
# takes pictures. See docs/device-tests.md.
#
#   scripts/ci/ios-devices.sh build <entry point>
#   scripts/ci/ios-devices.sh tour <iphone|ipad>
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
# system. Prints its identifier.
device() {
  local type runtime id
  type=$(xcrun simctl list devicetypes | grep -F "$1" | tail -1 | sed -E 's/.*\((com[^)]*)\).*/\1/')
  runtime=$(xcrun simctl list runtimes | grep -E "^iOS" | grep -v unavailable | tail -1 | grep -oE 'com\.apple\S+')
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
  local pictures=$out/$3 film failed=0
  mkdir -p "$pictures"
  xcrun simctl io "$1" recordVideo --codec h264 --force "$pictures/film.mp4" 2> /dev/null &
  film=$!
  (
    export TEST_RUNNER_JOURNEY=$PWD/test/devices/$2.journey
    export TEST_RUNNER_JOURNEY_OUTPUT=$pictures
    export TEST_RUNNER_JOURNEY_TRAITS=$4
    export TEST_RUNNER_JOURNEY_COMPANION=http://127.0.0.1:8812/
    [ -z "${5:-}" ] || export TEST_RUNNER_JOURNEY_CHAPTERS=$5
    xcode test-without-building -destination "id=$1" \
      -only-testing:RunnerUITests/JourneyUITests
  ) > "$pictures/xcodebuild.log" 2>&1 || failed=1
  kill -INT $film && wait $film || true
  cat "$pictures/journey.log" || tail -50 "$pictures/xcodebuild.log"
  return $failed
}

tour() {
  local id failed=0
  case $1 in
    iphone)
      id=$(device "iPhone 17 Pro (")
      walk "$id" tour iphone-light "ios phone" || failed=1
      xcrun simctl ui "$id" appearance dark
      walk "$id" tour iphone-dark "ios phone" || failed=1
      xcrun simctl ui "$id" appearance light
      xcrun simctl ui "$id" content_size extra-extra-extra-large
      walk "$id" tour iphone-large-text "ios phone" || failed=1
      xcrun simctl ui "$id" content_size accessibility-extra-large
      walk "$id" tour iphone-accessibility-text "ios phone" \
        "chats,answer,permission,composer,settings" || failed=1
      ;;
    ipad)
      id=$(device "iPad Pro 11-inch")
      walk "$id" tour ipad "ios tablet" || failed=1
      ;;
  esac
  return $failed
}

# The app as it is, with everything around it played by the companion.
app() {
  local id failed=0
  dart run test/devices/companion.dart > "$out/companion.log" 2>&1 &
  id=$(device "iPhone 17 (")
  xcrun simctl spawn "$id" log stream --style compact \
    --predicate 'process == "Runner" OR eventMessage CONTAINS "ai.flutterclaw"' \
    > "$out/system.log" 2> /dev/null &
  walk "$id" app app "ios phone" || failed=1
  kill %1 %2 || true
  if grep -n "test-key" "$out/system.log"; then
    echo "The key of the account is in the log of the system"
    failed=1
  fi
  if grep -nE "Unhandled|Fatal error|Terminating app" "$out/system.log" | head -20 | grep .; then failed=1; fi
  return $failed
}

"$@"
