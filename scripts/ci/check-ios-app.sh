#!/usr/bin/env bash
# Fails when an iOS app has something in it that the App Store would refuse.
#
#   scripts/ci/check-ios-app.sh <Runner.app|file.ipa>
set -euo pipefail

app=${1:?usage: check-ios-app.sh <Runner.app|file.ipa>}
if [ -f "$app" ]; then
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  unzip -qq "$app" -d "$work"
  app=$work
fi
has() { LC_ALL=C grep -raqF "$1" "$app"; }

# Without the call the app does make, this looked at the wrong files.
has requestWhenInUseAuthorization || { echo "FAIL: no code that asks for the location in $1" >&2; exit 1; }
# Routines that wait for a place ask for the location "always". Without the words for the user the system
# does not even show the question, and Apple refuses the app.
if has requestAlwaysAuthorization && ! has NSLocationAlwaysAndWhenInUseUsageDescription; then
  echo "FAIL: the app asks for the location \"always\" and does not say why." >&2
  exit 1
fi

# Linux starts from these two. Without them the app has none and only says so.
for file in kernel initrd; do
  if [ -z "$(find "$app" -path "*/Machine/$file" -size +0 -print -quit)" ]; then
    echo "FAIL: Machine/$file of Linux is missing in $1" >&2
    exit 1
  fi
done
