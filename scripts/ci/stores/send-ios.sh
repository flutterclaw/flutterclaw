#!/usr/bin/env bash
# Signs an archive of the iPhone app and sends it to App Store Connect. The certificate stays with Apple: a key of
# App Store Connect with the role "Admin" is all that this computer needs.
#
#   ASC_KEY_P8=… ASC_KEY_ID=… ASC_ISSUER_ID=… TEAM_ID=… send-ios.sh <Runner.xcarchive> <folder for the .ipa>
set -euo pipefail

archive=${1:?usage: send-ios.sh <Runner.xcarchive> <folder>}
out=${2:?usage: send-ios.sh <Runner.xcarchive> <folder>}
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
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
  xcodebuild -exportArchive -archivePath "$archive" -exportPath "$2" -exportOptionsPlist "$work/options.plist" \
    -allowProvisioningUpdates -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
}

# Into a file first, to see that the signature took nothing away.
rm -rf "$out"
export_archive export "$out"
"$(dirname "$0")/../check-ios-app.sh" "$out"/*.ipa
export_archive upload "$work/sent"
