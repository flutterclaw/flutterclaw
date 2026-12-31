#!/usr/bin/env bash
# Signs the APK and the App Bundle that scripts/build-release.sh made with the debug key, now with the key of the
# releases. So that key never lies where code of others runs, as it does in a build.
#
#   KEYSTORE=<the file in base64> STORE_PASSWORD=… KEY_ALIAS=… KEY_PASSWORD=… sign-android.sh <from> <to>
#   sign-android.sh --rehearse <from> <to>     # with a key that is made for the moment
set -euo pipefail

fail() { echo "ERROR: $*" >&2; exit 1; }
rehearse=false
if [ "${1:-}" = --rehearse ]; then
  rehearse=true
  shift
fi
from=${1:?usage: sign-android.sh [--rehearse] <from> <to>}
to=${2:?usage: sign-android.sh [--rehearse] <from> <to>}
release=$(cd "$(dirname "$0")/../.." && pwd)/build-release.sh

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
store=$work/keystore
if $rehearse; then
  export STORE_PASSWORD='for a #1 rehearsal=' KEY_PASSWORD='for a #1 rehearsal=' KEY_ALIAS=rehearsal
  keytool -genkeypair -keystore "$store" -storepass:env STORE_PASSWORD -alias "$KEY_ALIAS" -dname CN=Rehearsal \
    -keyalg RSA -keysize 2048 -validity 2
  certificate=$(keytool -exportcert -keystore "$store" -storepass:env STORE_PASSWORD -alias "$KEY_ALIAS" |
    openssl dgst -sha256 -r | cut -d' ' -f1)
else
  for name in KEYSTORE STORE_PASSWORD KEY_ALIAS KEY_PASSWORD; do
    [ -n "${!name:-}" ] || fail "the secret ANDROID_${name/KEYSTORE/KEYSTORE_BASE64} is missing. See docs/release.md."
  done
  base64 --decode <<< "$KEYSTORE" > "$store"
  # The one of version 1. Android updates an app only with the same.
  certificate=$(sed -n 's/^certificate=//p' "$release")
fi

tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 | sort -V | tail -n 1)
mkdir -p "$to"
for built in "$from"/*-debug-signed.*; do
  signed=$to/$(basename "${built/-debug-signed/}")
  case $built in
    *.apk)
      "$tools/apksigner" sign --ks "$store" --ks-pass env:STORE_PASSWORD --ks-key-alias "$KEY_ALIAS" \
        --key-pass env:KEY_PASSWORD --v4-signing-enabled false --in "$built" --out "$signed"
      # Each version of the tools names the signer in its own way. The source stamp is not the signature of the app.
      found=$("$tools/apksigner" verify --print-certs "$signed" |
        sed -n '/^Source Stamp/d; s/^.*certificate SHA-256 digest: //p' | sort -u)
      ;;
    *.aab)
      cp "$built" "$signed"
      # A bundle may carry only one signature, and jarsigner would put this one beside the other.
      zip -q --delete "$signed" META-INF/MANIFEST.MF 'META-INF/*.SF' 'META-INF/*.RSA'
      jarsigner -keystore "$store" -storepass:env STORE_PASSWORD -keypass:env KEY_PASSWORD "$signed" "$KEY_ALIAS" \
        > /dev/null
      [[ $(jarsigner -verify "$signed") == *"jar verified."* ]] || fail "the signature of $signed is not whole."
      found=$(keytool -printcert -jarfile "$signed" | sed -n 's/^.*SHA256: //p' | tr -d : | tr A-F a-f)
      ;;
    *) fail "what is $built?" ;;
  esac
  [ "$found" = "$certificate" ] || fail "$signed has the certificate $found and should have $certificate."
  echo "$(basename "$signed"): signed with the certificate $found"
done
