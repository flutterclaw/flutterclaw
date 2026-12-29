#!/usr/bin/env bash
# Runs the app on emulators, walks through the journeys of test/devices and
# takes pictures. See docs/device-tests.md.
#
#   scripts/ci/android-devices.sh build <entry point>
#   scripts/ci/android-devices.sh start <version of the API>
#   scripts/ci/android-devices.sh tour <light|dark|large|tablet>...
#   scripts/ci/android-devices.sh app
#   scripts/ci/android-devices.sh whatsapp
#
# Everything it finds goes to build/devices. With MODE=release the app is the one that people get.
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
  # The emulator crashes when Impeller draws, with an illegal instruction, so the app of the tests
  # draws with Skia.
  grep -q EnableImpeller android/app/src/main/AndroidManifest.xml ||
    sed -i 's|^    </application>|<meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false" />\n&|' \
      android/app/src/main/AndroidManifest.xml
  # Maven Central sometimes refuses the machines of GitHub for a moment.
  local try
  for try in 1 2 3; do
    flutter build apk "--${MODE:-debug}" --no-pub --target-platform android-x64 -t "$1" && break
    [ $try -lt 3 ]
    sleep 60
  done
  android/gradlew -p android/journeys --console=plain -q assembleDebugAndroidTest
  # The emulator needs the memory.
  android/gradlew --stop > /dev/null
}

# start <version of the API>: a new emulator.
start() {
  # The machine has hardware for this, but does not let everybody use it.
  sudo chmod 666 /dev/kvm
  local image="system-images;android-$1;google_apis;x86_64"
  (yes 2> /dev/null || true) | sdkmanager --install "$image" emulator platform-tools > /dev/null
  mkdir -p "$ANDROID_AVD_HOME"
  echo no | avdmanager create avd --force --name phone --package "$image" --device pixel_7
  boot
}

boot() {
  local emulator end=$((SECONDS + 300))
  adb kill-server
  # Vulkan in software is slow.
  (
    emulator -avd phone -no-window -no-audio -no-boot-anim -no-snapshot -feature -Vulkan \
      -gpu swiftshader_indirect -memory 4096 -cores 4 || echo "The emulator ended with $?"
  ) >> "$out/emulator.log" 2>&1 &
  emulator=$!
  until [ "$(adb shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ]; do
    if ! kill -0 $emulator 2> /dev/null || [ $SECONDS -gt $end ]; then
      echo "The emulator does not start"
      tail "$out/emulator.log"
      return 1
    fi
    sleep 1
  done
  # Every app that wants to know of the start is started now, one after the other, and meanwhile a
  # tap can get lost.
  timeout 180 adb shell am wait-for-broadcast-idle > /dev/null 2>&1 || true
  adb shell cmd overlay enable-exclusive --category \
    com.android.internal.systemui.navbar.gestural || true
}

# prepare <light|dark|large|tablet>: the app and how the system looks.
prepare() {
  adb install -r -g "build/app/outputs/flutter-apk/app-${MODE:-debug}.apk" > /dev/null
  adb install -r -g "$(find build/journeys -name '*-androidTest.apk')" > /dev/null
  adb shell cmd uimode night "$([ "$1" = dark ] && echo yes || echo no)"
  adb shell settings put system font_scale "$([ "$1" = large ] && echo 1.5 || echo 1.0)"
  if [ "$1" = tablet ]; then
    adb shell wm size 1920x1200
    adb shell wm density 240
  else
    adb shell wm size reset
    adb shell wm density reset
  fi
  # The emulator has the keyboard of the computer, and hides its own.
  adb shell settings put secure show_ime_with_hard_keyboard 1
  # The same time and a full battery in all pictures.
  adb shell settings put global sysui_demo_allowed 1
  demo exit
  demo enter
  demo clock -e hhmm 0941
  demo battery -e level 100 -e plugged false
  demo notifications -e visible false
}

demo() {
  local command=$1
  shift
  adb shell am broadcast -a com.android.systemui.demo -e command "$command" "$@" > /dev/null
}

# walk <journey> <directory> <traits> [chapter]: 0 when all went well, 2 when the
# emulator has ended on the way.
walk() {
  local name=${4:-all} result=0 film log
  name=${name// /-}
  adb shell rm -rf "/sdcard/Android/data/$tests/files"
  adb push -q "test/devices/$1.journey" /data/local/tmp/
  adb logcat -T 1 >> "$2/logcat.txt" &
  log=$!
  adb shell screenrecord --time-limit 0 --bit-rate 2000000 --size "${SIZE:-720x1600}" \
    /sdcard/film.mp4 &
  film=$!
  adb shell am instrument -w -e journey "/data/local/tmp/$1.journey" -e traits "$3" \
    ${4:+-e chapters "${4// /_}"} ${COMPANION:+-e companion "$COMPANION"} \
    "$tests/androidx.test.runner.AndroidJUnitRunner" > "$2/$name.log"
  grep -q "^OK (" "$2/$name.log" && rm "$2/$name.log" || result=1
  # Everything after this would wait forever for an emulator that has ended.
  adb get-state > /dev/null 2>&1 || return 2
  adb shell pkill -INT screenrecord || true
  wait $film || true
  kill $log
  adb pull -q /sdcard/film.mp4 "$2/$name.mp4" || true
  adb pull -q "/sdcard/Android/data/$tests/files/." "$2/new" || true
  cat "$2/new/journey.log" | tee -a "$2/journey.log"
  rm -f "$2/new/journey.log"
  mv "$2/new/"* "$2/" 2> /dev/null || true
  rm -rf "$2/new"
  return $result
}

# Chapter by chapter: if the emulator crashes, a new one goes on where it was.
tour() {
  local failed=0 look pictures kind chapter result try
  for look in "$@"; do
    pictures=$out/android-$look
    kind=phone
    SIZE=720x1600
    if [ "$look" = tablet ]; then
      kind=tablet
      SIZE=1280x800
    fi
    mkdir -p "$pictures"
    adb get-state > /dev/null 2>&1 || boot
    prepare "$look"
    while read -r chapter <&3; do
      for try in 1 2 3; do
        result=0
        walk tour "$pictures" "android,$kind" "$chapter" || result=$?
        [ $result = 2 ] || break
        echo "The emulator has crashed in “$chapter” (attempt $try)"
        boot
        prepare "$look"
      done
      [ $result = 0 ] || failed=1
    done 3< <(sed -n 's/^chapter //p' test/devices/tour.journey)
  done
  return $failed
}

# The app as it is, with everything around it played by the companion.
app() {
  local failed=0
  dart run test/devices/companion.dart > "$out/companion.log" 2>&1 &
  real moving || failed=1
  real app || failed=1
  kill %1 || true
  return $failed
}

# The real WhatsApp, until it shows its code. Only by hand.
whatsapp() {
  local failed=0
  dart run test/devices/companion.dart > "$out/companion.log" 2>&1 &
  real whatsapp || failed=1
  kill %1 || true
  return $failed
}

# real <journey>: from the first start on. The chapters build on
# each other, so it begins again after a crash of the emulator.
real() {
  local pictures failed=1 result try
  for try in 1 2 3; do
    pictures=$out/$1-$try
    mkdir -p "$pictures"
    adb get-state > /dev/null 2>&1 || boot
    adb uninstall "$app" > /dev/null 2>&1 || true
    prepare light
    [ "$1" != moving ] || bring_old_home
    # A guest at a computer reaches the phone here.
    adb forward tcp:9120 tcp:9120
    adb forward tcp:18789 tcp:18789
    result=0
    COMPANION=http://10.0.2.2:8812/ walk "$1" "$pictures" "android,phone" || result=$?
    if [ $result != 2 ]; then
      failed=$result
      break
    fi
    echo "The emulator has crashed (attempt $try)"
  done
  adb shell dumpsys activity services "$app" > "$pictures/services.txt"
  adb shell dumpsys notification --noredact | grep -A60 "pkg=$app" > "$pictures/notifications.txt" || true
  if grep -n "test-key" "$pictures/logcat.txt"; then
    echo "The key of the account is in the log of the system"
    failed=1
  fi
  # The app writes its own log there as well, with what nobody has caught.
  if grep -nE "Unhandled|app\.errors:|FATAL EXCEPTION|ANR in $app" "$pictures/logcat.txt" | head -20 | grep .; then
    failed=1
  fi
  return $failed
}

# The data of version 1, where version 1 kept it. Only root can put it there: `run-as` is for debug builds.
bring_old_home() {
  local data=/data/data/$app owner label
  rm -rf build/old-home
  dart run test/devices/old_home.dart build/old-home http://10.0.2.2:8811/v1
  adb root
  adb wait-for-device
  owner=$(adb shell stat -c %u "$data" | tr -d '\r')
  label=$(adb shell stat -c %C "$data" | tr -d '\r')
  adb shell mkdir -p "$data/app_flutter"
  tar -C build/old-home -c flutterclaw | adb exec-in tar -x -C "$data/app_flutter"
  adb shell chown -R "$owner:$owner" "$data/app_flutter"
  adb shell chcon -R "$label" "$data/app_flutter"
  adb shell ls "$data/app_flutter/flutterclaw/config.json"
  adb unroot
  adb wait-for-device
}

"$@"
