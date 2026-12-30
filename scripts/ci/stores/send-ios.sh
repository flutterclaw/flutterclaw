#!/usr/bin/env bash
# Signs an archive of the iPhone app and sends it to App Store Connect. The certificate stays with Apple: a key of
# App Store Connect with the role "Admin" is all that this Mac needs.
#
#   send-ios.sh <Runner.xcarchive> <build> <folder for the .ipa>
#
# ASC_KEY_P8, ASC_KEY_ID and ASC_ISSUER_ID are the key, and TEAM_ID is the team that signs.
#
# When the folder has an .ipa already, an earlier try has sent it, and there is nothing to do.
set -euo pipefail

usage="usage: send-ios.sh <Runner.xcarchive> <build> <folder>"
archive=${1:?$usage}
build=${2:?$usage}
out=${3:?$usage}
here=$(cd "$(dirname "$0")" && pwd)

if [ -n "$(find "$out" -name '*.ipa' 2> /dev/null)" ]; then
  echo "An earlier try has sent it."
  exit
fi
# It also stops when a secret is missing.
python3 "$here/testflight.py" check "$build"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
key=$work/AuthKey_$ASC_KEY_ID.p8
(umask 077 && printf '%s\n' "$ASC_KEY_P8" > "$key")

export_archive() {
  cat > "$work/options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
  xcodebuild -exportArchive -archivePath "$archive" -exportPath "$2" -exportOptionsPlist "$work/options.plist" \
    -allowProvisioningUpdates -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
}

# Into a file first, to see that the signature took nothing away.
export_archive export "$work/signed"
"$here/../check-ios-app.sh" "$work"/signed/*.ipa
export_archive upload "$work/sent"
mkdir -p "$out"
cp "$work"/signed/*.ipa "$out"
