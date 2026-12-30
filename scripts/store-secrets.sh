#!/usr/bin/env bash
# Gives GitHub what the workflow "stores" signs and sends with. Run it once, in the clone that has
# android/key.properties:
#
#   scripts/store-secrets.sh <AuthKey_….p8> [<key of the service account for Google Play>.json]
#
# It shows none of it, and GitHub shows it to nobody afterwards. docs/release.md says where the two files come from.
set -euo pipefail

repository=${FC_REPOSITORY:-flutterclaw/flutterclaw}
fail() { echo "ERROR: $*" >&2; exit 1; }

apple=
google=
for file in "$@"; do
  [ -f "$file" ] || fail "$file is not there."
  case $file in
    *.p8) [ -z "$apple" ] || fail "two keys of Apple: $apple and $file"; apple=$file ;;
    *.json) google=$file ;;
    *) fail "$file is neither a .p8 nor a .json." ;;
  esac
done
[ -n "$apple" ] || fail "usage: store-secrets.sh <AuthKey_….p8> [<service account>.json]"
key_id=$(basename "$apple" .p8)
key_id=${key_id#AuthKey_}
[[ $key_id =~ ^[A-Z0-9]{10}$ ]] || fail "the file has to keep the name that Apple gave it: AuthKey_<id>.p8"
command -v gh > /dev/null || fail "gh is missing. Install it with: brew install gh"
gh auth status > /dev/null 2>&1 || fail "gh is not signed in. Run: gh auth login"

cd "$(git rev-parse --show-toplevel)"
[ -f android/key.properties ] || fail "there is no android/key.properties in $PWD."
value() { sed -n "s/^ *$1 *[=:] *//p" android/key.properties | tr -d '\r' | head -n 1; }
store=$(value storeFile)
# As Gradle reads it: from android/app.
case $store in /*) ;; *) store=android/app/$store ;; esac
[ -f "$store" ] || fail "android/key.properties names $store, which is not there."
for name in storePassword keyAlias keyPassword; do
  [ -n "$(value $name)" ] || fail "android/key.properties has no $name."
done

issuer=${ASC_ISSUER_ID:-}
if [ -z "$issuer" ]; then
  echo "The Issuer ID is above the list of keys: App Store Connect, Users and Access, Integrations."
  read -r -p "Issuer ID: " issuer < /dev/tty
fi
[[ $issuer =~ ^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$ ]] || fail "that is no Issuer ID."

put() { gh secret set "$1" --repo "$repository"; }
base64 < "$store" | put ANDROID_KEYSTORE_BASE64
value storePassword | put ANDROID_STORE_PASSWORD
value keyAlias | put ANDROID_KEY_ALIAS
value keyPassword | put ANDROID_KEY_PASSWORD
put ASC_KEY_P8 < "$apple"
put ASC_KEY_ID <<< "$key_id"
put ASC_ISSUER_ID <<< "$issuer"
if [ -n "$google" ]; then put PLAY_SERVICE_ACCOUNT_JSON < "$google"; fi
echo "GitHub has all it needs$([ -n "$google" ] || echo " but the key for Google Play")."
