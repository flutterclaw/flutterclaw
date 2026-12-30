#!/usr/bin/env bash
# Gives GitHub what the workflow "stores" signs and sends with. Run it once, in the clone that has
# android/key.properties:
#
#   scripts/store-secrets.sh <AuthKey_….p8> [<key of the service account for Google Play>.json]
#
# The second file can also come later, alone. docs/release.md says where both come from.
#
# It shows none of it, and GitHub shows it to nobody afterwards. The secrets lie in the environment "stores", which
# opens only for a tag v*, and only when you agree on the page of the run.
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
[ -n "$apple$google" ] || fail "usage: store-secrets.sh <AuthKey_….p8> [<service account>.json]"
if [ -n "$google" ]; then
  grep -q '"service_account"' "$google" || fail "$google is not the key of a service account."
fi
command -v gh > /dev/null || fail "gh is missing. Install it with: brew install gh"
gh auth status > /dev/null 2>&1 || fail "gh is not signed in. Run: gh auth login"

# As Gradle reads the file: a backslash only says that the next character counts as it is.
value() { sed -n "s/^ *$1 *[=:] *//p" "$properties" | tr -d '\r' | head -n 1 | sed 's/\\\(.\)/\1/g'; }

if [ -n "$apple" ]; then
  grep -q 'BEGIN PRIVATE KEY' "$apple" || fail "$apple is not a key."
  key_id=$(basename "$apple" .p8)
  key_id=${key_id#AuthKey_}
  [[ $key_id =~ ^[A-Z0-9]{10}$ ]] || fail "the file has to keep the name that Apple gave it: AuthKey_<id>.p8"

  root=$(git rev-parse --show-toplevel)
  properties=$root/android/key.properties
  [ -f "$properties" ] || fail "there is no $properties."
  store=$(value storeFile)
  case $store in /*) ;; *) store=$root/android/app/$store ;; esac
  [ -f "$store" ] || fail "$properties names $store, which is not there."
  for name in storePassword keyAlias keyPassword; do
    [ -n "$(value $name)" ] || fail "$properties has no $name."
  done

  issuer=${ASC_ISSUER_ID:-}
  if [ -z "$issuer" ]; then
    echo "The Issuer ID is above the list of keys: App Store Connect, Users and Access, Integrations."
    read -r -p "Issuer ID: " issuer < /dev/tty
  fi
  [[ $issuer =~ ^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$ ]] || fail "that is no Issuer ID."
fi

# The guard comes before the secrets.
environment=repos/$repository/environments/stores
gh api --silent -X PUT "$environment" --input - <<JSON ||
{
  "reviewers": [{"type": "User", "id": $(gh api user --jq .id)}],
  "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}
}
JSON
  fail "only an administrator of $repository can do this."
rules=$environment/deployment-branch-policies
if [ "$(gh api "$rules" --jq '[.branch_policies[] | select(.name == "v*")] | length')" = 0 ]; then
  gh api --silent "$rules" -f 'name=v*' -f type=tag
fi

put() { gh secret set "$1" --repo "$repository" --env stores; }
if [ -n "$apple" ]; then
  base64 < "$store" | put ANDROID_KEYSTORE_BASE64
  value storePassword | put ANDROID_STORE_PASSWORD
  value keyAlias | put ANDROID_KEY_ALIAS
  value keyPassword | put ANDROID_KEY_PASSWORD
  put ASC_KEY_P8 < "$apple"
  put ASC_KEY_ID <<< "$key_id"
  put ASC_ISSUER_ID <<< "$issuer"
fi
if [ -n "$google" ]; then put PLAY_SERVICE_ACCOUNT_JSON < "$google"; fi
echo "Done. GitHub asks you before it uses any of this."
