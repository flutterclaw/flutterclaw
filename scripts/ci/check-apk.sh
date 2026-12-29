#!/usr/bin/env bash
# Fails when an APK has something in it that a store or a phone would refuse, or grew too much.
#
#   scripts/ci/check-apk.sh <apk> <play|full>
#
# FC_APK_BUDGET_MB changes the largest size that is allowed. It leaves a quarter of room above the
# size of the edition for all three kinds of processors. Debug builds hold the Dart VM and all
# symbols, so they may be larger.
#
# `play` keeps its libraries as they are, so its APK is larger, although it holds less. Nobody
# downloads that one: Google Play makes a package of about 30 MB for one phone from the bundle.
set -euo pipefail

apk=${1:?usage: check-apk.sh <apk> <play|full>}
flavor=${2:?usage: check-apk.sh <apk> <play|full>}
case $flavor in
  play) release=220 debug=280 ;;
  full) release=98 debug=175 ;;
  *) echo "Unknown flavor: $flavor" >&2; exit 2 ;;
esac

sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:?ANDROID_HOME is not set}}
newest() { find "$1" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1; }
tools=$(newest "$sdk/build-tools")
readelf=$(find "$(newest "$sdk/ndk")/toolchains/llvm/prebuilt" -name llvm-readelf | head -n 1)
[ -n "$readelf" ] || { echo "llvm-readelf is not in the NDK" >&2; exit 2; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
fail() { echo "FAIL: $*" >&2; failures=$((failures + 1)); }

# Phones with memory pages of 16 KB load a library only when both the file and its place in the
# APK follow them.
"$tools/zipalign" -c -P 16 4 "$apk" > /dev/null || fail "not aligned for pages of 16 KB"
unzip -qq "$apk" 'lib/*' -d "$work" || fail "has no native libraries"
while IFS= read -r library; do
  smallest=$("$readelf" -Wl "$library" | awk '$1 == "LOAD" { print $NF }' | sort -u |
    while read -r alignment; do echo $((alignment)); done | sort -n | head -n 1)
  if [ -z "$smallest" ] || [ "$smallest" -lt 16384 ]; then
    fail "${library#"$work"/} is aligned to ${smallest:-nothing}, not to 16384"
  fi
done < <(find "$work/lib/arm64-v8a" "$work/lib/x86_64" -name '*.so' 2> /dev/null)

"$tools/aapt2" dump xmltree --file AndroidManifest.xml "$apk" > "$work/manifest.txt"
has() { grep -q "$1" "$work/manifest.txt"; }
libraries=$(unzip -Z1 "$apk" 'lib/*')

# A plugin can ask for hardware without saying so, and the store then hides the app from every
# phone that lacks it.
while IFS= read -r feature; do
  fail "phones without $feature could not install it"
done < <("$tools/aapt2" dump badging "$apk" 2> /dev/null |
  sed -n "s/^ *uses-feature: name='\([^']*\)'.*/\1/p" | grep -vx android.hardware.faketouch)

# The Play Console wants a declaration for each type of foreground service. The
# services of the app use connectedDevice (0x10) with microphone (0x80), and mediaPlayback (0x2); a
# plugin must not add another.
while IFS= read -r type; do
  fail "a foreground service has the type $type"
done < <(sed -n 's/.*:foregroundServiceType([^)]*)=//p' "$work/manifest.txt" | sort -u |
  grep -vx -e 0x00000090 -e 0x00000002)

if [ "$flavor" = play ]; then
  if grep -q 'proot\|fcproc' <<< "$libraries"; then fail "holds the sandbox"; fi
  for word in BIND_ACCESSIBILITY_SERVICE BIND_NOTIFICATION_LISTENER_SERVICE QUERY_ALL_PACKAGES \
    SYSTEM_ALERT_WINDOW MANAGE_EXTERNAL_STORAGE REQUEST_INSTALL_PACKAGES \
    READ_MEDIA_IMAGES READ_MEDIA_VIDEO REQUEST_IGNORE_BATTERY_OPTIMIZATIONS \
    ACCESS_BACKGROUND_LOCATION; do
    if has "$word"; then fail "the manifest has $word"; fi
  done
else
  for abi in $(cut -d/ -f2 <<< "$libraries" | sort -u); do
    for name in libproot.so libproot-loader.so libfcproc.so; do
      grep -qx "lib/$abi/$name" <<< "$libraries" || fail "$name is missing for $abi"
    done
  done
  has BIND_ACCESSIBILITY_SERVICE || fail "screen control is missing"
  has BIND_NOTIFICATION_LISTENER_SERVICE || fail "reading notifications is missing"
  has REQUEST_IGNORE_BATTERY_OPTIMIZATIONS || fail "asking for the battery is missing"
  has ACCESS_BACKGROUND_LOCATION || fail "routines cannot wait for a place"
  # Android 10 and later only run programs that the installer unpacked.
  has 'extractNativeLibs.*=true' || fail "the libraries would not be unpacked"
fi

# Neither edition wakes the phone to the second.
for word in SCHEDULE_EXACT_ALARM USE_EXACT_ALARM; do
  if has "$word"; then fail "the manifest has $word"; fi
done

if has 'debuggable.*=true'; then budget=$debug; else budget=$release; fi
budget=${FC_APK_BUDGET_MB:-$budget}
size=$(($(stat -c %s "$apk") / 1024 / 1024))
echo "$(basename "$apk"): $size MB of $budget MB, $(cut -d/ -f2 <<< "$libraries" | sort -u | tr '\n' ' ')"
if [ "$size" -gt "$budget" ]; then fail "$size MB is more than $budget MB"; fi

[ "$failures" -eq 0 ] || exit 1
echo "OK"
