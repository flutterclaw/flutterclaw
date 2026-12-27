#!/usr/bin/env bash
# Runs the app on emulators, walks through the journeys of test/devices and
# takes pictures. See docs/device-tests.md.
#
#   scripts/ci/android-devices.sh build <play|full> <entry point>
#   scripts/ci/android-devices.sh start <version of the API>
#   scripts/ci/android-devices.sh tour <phone|tablet>
#   scripts/ci/android-devices.sh app <play|full>
#
# Everything it finds goes to build/devices.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/build/devices
mkdir -p "$out"
app=ai.flutterclaw.flutterclaw
tests=ai.flutterclaw.journeys.test
# The tools do not agree on this by themselves when XDG_CONFIG_HOME is set.
export ANDROID_AVD_HOME=$HOME/.android/avd
PATH=$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH

build() {
  flutter build apk --debug --no-pub --flavor "$1" --target-platform android-x64 -t "$2"
  android/gradlew -p android/journeys --console=plain -q assembleDebugAndroidTest
  # The emulator needs the memory.
  android/gradlew --stop > /dev/null
}

# start <version of the API>: a new emulator.
start() {
  # The machine has hardware for this, but does not let everybody use it.
  sudo chmod 666 /dev/kvm
  local image="system-images;android-$1;${IMAGE:-google_apis};x86_64"
  (yes 2> /dev/null || true) | sdkmanager --install "$image" emulator platform-tools > /dev/null
  if [ -n "${BUILD:-}" ]; then
    curl -sSfo "$RUNNER_TEMP/emulator.zip" \
      "https://dl.google.com/android/repository/emulator-linux_x64-$BUILD.zip"
    rm -rf "$ANDROID_HOME/emulator"
    unzip -q "$RUNNER_TEMP/emulator.zip" -d "$ANDROID_HOME"
  fi
  mkdir -p "$ANDROID_AVD_HOME"
  echo no | avdmanager create avd --force --name "api$1" --package "$image" --device pixel_7
  # The emulator ends without a word when an app draws with Vulkan in software.
  nohup emulator -avd "api$1" -no-window -no-audio -no-boot-anim -no-snapshot \
    -feature -Vulkan -gpu "${GPU:-swiftshader_indirect}" -memory 4096 -cores "${CORES:-4}" ${EMULATOR:-} > "$out/emulator.log" 2>&1 &
  local emulator=$!
  until [ "$(adb shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ]; do
    kill -0 $emulator 2> /dev/null || { cat "$out/emulator.log"; return 1; }
    [ $SECONDS -lt 600 ] || { echo "The emulator does not start"; return 1; }
    sleep 1
  done
  adb shell cmd overlay enable-exclusive --category \
    com.android.internal.systemui.navbar.gestural || true
  adb shell settings put global sysui_demo_allowed 1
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
  # All the time, for the case that the emulator does not live until the end.
  adb logcat > "$pictures/logcat.txt" &
  local log=$!
  # The same time and a full battery in all pictures.
  demo enter
  demo clock -e hhmm 0941
  demo battery -e level 100 -e plugged false
  demo network -e wifi show -e level 4
  demo notifications -e visible false
  [ -n "${NOFILM:-}" ] || adb shell screenrecord --time-limit 0 --bit-rate 2000000 --size "${SIZE:-720x1600}" \
    /sdcard/film.mp4 &
  local film=$!
  adb shell am instrument -w -e journey "/data/local/tmp/$1.journey" -e traits "$3" \
    ${4:+-e chapters "$4"} ${COMPANION:+-e companion "$COMPANION"} \
    "$tests/androidx.test.runner.AndroidJUnitRunner" > "$pictures/instrument.log"
  # Everything after this would wait forever for an emulator that has ended.
  if ! adb get-state > /dev/null; then
    adb devices -l
    pgrep -a qemu | cut -c1-200
    free -m
    tail -20 "$out/emulator.log"
    sudo dmesg | tail -5
    return 1
  fi
  adb shell pkill -INT screenrecord || true
  wait $film || true
  adb pull -q /sdcard/film.mp4 "$pictures" || true
  grep -q "^OK (" "$pictures/instrument.log" || failed=1
  kill $log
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
      SIZE=1280x800 walk tour android-tablet android,tablet || failed=1
      adb shell wm size reset
      adb shell wm density reset
      ;;
  esac
  return $failed
}

# The app as it is, with everything around it played by the companion.
app() {
  local failed=0 log=$out/app-$1/logcat.txt
  dart run test/devices/companion.dart > "$out/companion.log" 2>&1 &
  install "$1"
  # A guest at a computer reaches the phone here.
  adb forward tcp:9120 tcp:9120
  adb forward tcp:18789 tcp:18789
  COMPANION=http://10.0.2.2:8812/ walk app "app-$1" android,phone || failed=1
  kill %1 || true
  adb shell dumpsys activity services "$app" > "$out/app-$1/services.txt"
  adb shell dumpsys notification --noredact | grep -A60 "pkg=$app" > "$out/app-$1/notifications.txt" || true
  if grep -n "test-key" "$log"; then
    echo "The key of the account is in the log of the system"
    failed=1
  fi
  if grep -nE "Unhandled|FATAL EXCEPTION|ANR in $app" "$log" | head -20 | grep .; then failed=1; fi
  return $failed
}

"$@"
