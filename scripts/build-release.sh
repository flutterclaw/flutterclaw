#!/usr/bin/env bash
# Builds what gets released, into build/release/:
#   the App Bundle for Google Play,
#   the APK for GitHub, which is the same app,
#   the IPA for App Store Connect (on macOS only).
#
#   scripts/build-release.sh [android|ios|all] [--bump] [--debug-signing] [--new-key]
#
# --bump           raises the build number in pubspec.yaml first
# --debug-signing  signs Android with the debug key, for tests only. Without it, a release needs
#                  android/key.properties. A debug-signed app can never be updated by a real one.
# --new-key        signs Android with another key than version 1. Everybody who has the app has to
#                  remove it first, with all its data.
#
# See docs/release.md.
set -euo pipefail

# What the app is called at Google, Dropbox and GitHub, by whoever builds it. See docs/release.md.
defines=()
for file in google.local.json connectors.local.json; do
  if [[ -f "$(dirname "${BASH_SOURCE[0]}")/../$file" ]]; then defines+=("--dart-define-from-file=$file"); fi
done

usage() { echo "usage: $0 [android|ios|all] [--bump] [--debug-signing] [--new-key]"; }
fail() { echo "ERROR: $*" >&2; exit 1; }

target=all
bump=false
debug_signing=false
new_key=false
for argument in "$@"; do
  case $argument in
    android | ios | all) target=$argument ;;
    --bump) bump=true ;;
    --debug-signing) debug_signing=true ;;
    --new-key) new_key=true ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."
out=build/release

# The certificate of the releases since 1.0.8. Android updates an app only with one of the same.
certificate=175fac6a5c90659f9c44497699cb98d8124035dbd7ddc82c3c2a7669cb94b8b1

# Stops when android/key.properties names a key with another certificate.
check_key() {
  # As Gradle reads the file: a backslash only says that the next character counts as it is.
  value() { sed -n "s/^ *$1 *[=:] *//p" android/key.properties | tr -d '\r' | head -n 1 | sed 's/\\\(.\)/\1/g'; }
  local store found
  store=$(value storeFile)
  # As Gradle reads it: from android/app.
  case $store in /*) ;; *) store=android/app/$store ;; esac
  [ -f "$store" ] || fail "android/key.properties names $store, which is not there."
  found=$(KEY_PASSWORD=$(value storePassword) keytool -exportcert -keystore "$store" \
    -alias "$(value keyAlias)" -storepass:env KEY_PASSWORD 2> /dev/null |
    openssl dgst -sha256 -r | cut -d' ' -f1) ||
    fail "keytool cannot read the key. Check the password and the alias in android/key.properties."
  [ "$found" = "$certificate" ] || fail "this is not the key of version 1, so no installed app" \
    "could be updated. Its certificate has the SHA-256 $found. Pass --new-key if that is meant."
}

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
  elif ! $new_key; then
    check_key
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
[ -f connectors.local.json ] || echo "No connectors.local.json: no Dropbox, and a key for GitHub. See docs/release.md."

flutter pub get --enforce-lockfile
mkdir -p "$out"

if $build_android; then
  flutter build apk --release ${defines[@]+"${defines[@]}"}
  apk="$out/flutterclaw-$name-$number$suffix.apk"
  cp build/app/outputs/flutter-apk/app-release.apk "$apk"
  # The check uses the tools of GNU.
  if [ "$(uname -s)" = Linux ]; then scripts/ci/check-apk.sh "$apk"; fi

  flutter build appbundle --release ${defines[@]+"${defines[@]}"}
  bundle="$out/flutterclaw-$name-$number$suffix.aab"
  cp build/app/outputs/bundle/release/app-release.aab "$bundle"
  for abi in arm64-v8a armeabi-v7a x86_64; do
    unzip -Z1 "$bundle" "base/lib/$abi/libproot.so" > /dev/null || fail "$bundle has no Linux for $abi"
  done
fi

if $build_ios; then
  # Flutter also ends well when the app is built and only its signing failed. So that no older file is taken
  # for the new one, there is none before.
  rm -rf build/ios/ipa
  # The package of geolocator reads this and leaves out its call that asks for the location
  # "always". Only our own code asks for that, when a routine waits for a place.
  BYPASS_PERMISSION_LOCATION_ALWAYS=1 flutter build ipa --release \
    ${defines[@]+"${defines[@]}"}
  ipa=$(find build/ios/ipa -name '*.ipa' 2> /dev/null | head -n 1) || true
  [ -n "$ipa" ] || fail "the app was built but not signed. What Xcode said is above, below" \
    "\"Encountered error while creating the IPA\"."
  scripts/ci/check-ios-app.sh "$ipa"
  cp "$ipa" "$out/flutterclaw-$name-$number.ipa"
fi

ls -l "$out"
if $bump; then echo "Commit pubspec.yaml: build number $number."; fi
