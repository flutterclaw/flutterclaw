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
if has requestAlwaysAuthorization; then
  echo "FAIL: the app can ask for the location \"always\"." >&2
  echo "Build it with BYPASS_PERMISSION_LOCATION_ALWAYS=1. scripts/build-release.sh says why." >&2
  exit 1
fi
