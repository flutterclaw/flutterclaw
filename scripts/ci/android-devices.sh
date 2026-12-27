#!/usr/bin/env bash
# Runs the app on emulators, walks through the journeys of test/devices and
# takes pictures. See docs/device-tests.md.
#
#   scripts/ci/android-devices.sh build <play|full> <entry point>
#   scripts/ci/android-devices.sh start <version of the API>
#   scripts/ci/android-devices.sh tour <phone|tablet>
#
# Everything it finds goes to build/devices.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/build/devices
mkdir -p "$out"
app=ai.flutterclaw.flutterclaw
tests=ai.flutterclaw.journeys.test
PATH=$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH

build() {
  flutter build apk --debug --no-pub --flavor "$1" --target-platform android-x64 -t "$2"
  android/gradlew -p android/journeys --console=plain -q assembleDebugAndroidTest
}

# start <version of the API>: a new emulator.
start() {
  # The machine has hardware for this, but does not let everybody use it.
  sudo chmod 666 /dev/kvm
  local image="system-images;android-$1;google_apis;x86_64"
  yes 2> /dev/null | sdkmanager --install "$image" emulator platform-tools > /dev/null
  echo no | avdmanager create avd --force --name "api$1" --package "$image" --device pixel_7
  nohup emulator -avd "api$1" -no-window -no-audio -no-boot-anim -no-snapshot \
    -gpu swiftshader_indirect -memory 4096 -cores 4 > "$out/emulator.log" 2>&1 &
  timeout 300 adb wait-for-device shell \
    'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 1; done'
  # The same time and a full battery in all pictures.
  adb shell settings put global sysui_demo_allowed 1
  demo enter
  demo clock -e hhmm 0941
  demo battery -e level 100 -e plugged false
  demo network -e wifi show -e level 4
  demo notifications -e visible false
  adb shell cmd overlay enable-exclusive --category \
    com.android.internal.systemui.navbar.gestural || true
}

demo() {
  local command=$1
  shift
  adb shell am broadcast -a com.android.systemui.demo -e command "$command" "$@" > /dev/null
}

install() {
  adb install -r -g "build/app/outputs/flutter-apk/app-$1-debug.apk"
  adb install -r -g "$(find build/journeys -name '*-androidTest.apk')"
}

# walk <journey> <name of the pictures> <traits> [chapters]
walk() {
  local pictures=$out/$2 failed=0
  mkdir -p "$pictures"
  adb shell rm -rf "/sdcard/Android/data/$tests/files"
  adb push -q "test/devices/$1.journey" /data/local/tmp/
  adb logcat -c
  adb emu screenrecord start --time-limit 1500 "$pictures/film.webm" > /dev/null || true
  adb shell am instrument -w -e journey "/data/local/tmp/$1.journey" -e traits "$3" \
    ${4:+-e chapters "$4"} ${COMPANION:+-e companion "$COMPANION"} \
    "$tests/androidx.test.runner.AndroidJUnitRunner" > "$pictures/instrument.log"
  adb emu screenrecord stop > /dev/null || true
  grep -q "^OK (" "$pictures/instrument.log" || failed=1
  adb logcat -d > "$pictures/logcat.txt"
  adb pull -q "/sdcard/Android/data/$tests/files/." "$pictures" || true
  cat "$pictures/journey.log" || cat "$pictures/instrument.log"
  return $failed
}

tour() {
  local failed=0
  install full
  case $1 in
    phone)
      walk tour android-light android,phone || failed=1
      adb shell cmd uimode night yes
      walk tour android-dark android,phone || failed=1
      adb shell cmd uimode night no
      adb shell settings put system font_scale 1.5
      walk tour android-large-text android,phone || failed=1
      adb shell settings put system font_scale 1.0
      ;;
    tablet)
      adb shell wm size 2560x1600
      adb shell wm density 320
      walk tour android-tablet android,tablet || failed=1
      adb shell wm size reset
      adb shell wm density reset
      ;;
  esac
  return $failed
}

"$@"
