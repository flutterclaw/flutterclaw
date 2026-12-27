#!/usr/bin/env bash
# Builds what gets released, into build/release/:
#   the App Bundle of the `play` edition for Google Play,
#   the APK of the `full` edition for GitHub and F-Droid,
#   the IPA for App Store Connect (on macOS only).
#
#   scripts/build-release.sh [android|ios|all] [--bump] [--debug-signing]
#
# --bump           raises the build number in pubspec.yaml first
# --debug-signing  signs Android with the debug key, for tests only. Without it, a release needs
#                  android/key.properties. A debug-signed app can never be updated by a real one.
#
# See docs/release.md.
set -euo pipefail

usage() { echo "usage: $0 [android|ios|all] [--bump] [--debug-signing]"; }
fail() { echo "ERROR: $*" >&2; exit 1; }

target=all
bump=false
debug_signing=false
for argument in "$@"; do
  case $argument in
    android | ios | all) target=$argument ;;
    --bump) bump=true ;;
    --debug-signing) debug_signing=true ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."
out=build/release

build_android=false
build_ios=false
case $target in
  android) build_android=true ;;
  ios)
    [ "$(uname -s)" = Darwin ] || fail "iOS builds need macOS"
    build_ios=true
    ;;
  all)
    build_android=true
    if [ "$(uname -s)" = Darwin ]; then build_ios=true; else echo "Not macOS: no iOS build."; fi
    ;;
esac

# Everything that can stop the build is looked at before anything changes.
suffix=
if $build_android; then
  # Gradle would take this from the environment of the caller too.
  unset ORG_GRADLE_PROJECT_allowDebugSigning
  if $debug_signing; then
    export ORG_GRADLE_PROJECT_allowDebugSigning=true
    [ -f android/key.properties ] || suffix=-debug-signed
  elif [ ! -f android/key.properties ]; then
    fail "android/key.properties is missing. See docs/release.md, or pass --debug-signing."
  fi
  if ls android/app/src/main/jniLibs/*/libproot*.so > /dev/null 2>&1; then
    fail "the sandbox is in src/main, so the play edition would ship it. Move it to src/full."
  fi
fi

version=$(sed -n 's/^version: *//p' pubspec.yaml)
name=${version%+*}
number=${version#*+}
if $bump; then
  number=$((number + 1))
  changed=$(mktemp)
  sed "s/^version: .*/version: $name+$number/" pubspec.yaml > "$changed"
  cat "$changed" > pubspec.yaml
  rm "$changed"
fi
echo "FlutterClaw $name ($number)"

flutter pub get --enforce-lockfile
mkdir -p "$out"

if $build_android; then
  flutter build appbundle --release --flavor play
  cp build/app/outputs/bundle/playRelease/app-play-release.aab \
    "$out/flutterclaw-$name-$number-play$suffix.aab"

  flutter build apk --release --flavor full
  apk="$out/flutterclaw-$name-$number-full$suffix.apk"
  cp build/app/outputs/flutter-apk/app-full-release.apk "$apk"
  # The check uses the tools of GNU.
  if [ "$(uname -s)" = Linux ]; then scripts/ci/check-apk.sh "$apk" full; fi
fi

if $build_ios; then
  # The package of geolocator reads this and leaves out the call that asks for the location
  # "always". Apple finds that call in the code and wants to know why, although this app only asks
  # while it is used.
  BYPASS_PERMISSION_LOCATION_ALWAYS=1 flutter build ipa --release
  for ipa in build/ios/ipa/*.ipa; do
    scripts/ci/check-ios-app.sh "$ipa"
    cp "$ipa" "$out/flutterclaw-$name-$number.ipa"
  done
fi

ls -l "$out"
if $bump; then echo "Commit pubspec.yaml: build number $number."; fi
