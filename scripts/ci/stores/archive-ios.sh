#!/usr/bin/env bash
# Makes the archive of the iPhone app on a Mac without any certificate. Each part gets a signature of nobody ("ad hoc"),
# which only says what the part may do: send-ios.sh signs for Apple with the rights that it finds there, and leaves out
# in silence what is not.
#
#   archive-ios.sh <Runner.xcarchive>
set -euo pipefail

archive=${1:?usage: archive-ios.sh <Runner.xcarchive>}
cd "$(dirname "$0")/../../.."

defines=()
if [ -f connectors.local.json ]; then defines=(--dart-define-from-file=connectors.local.json); fi
flutter build ios --release --config-only --no-codesign --no-pub ${defines[@]+"${defines[@]}"}
# As in scripts/build-release.sh, which says why.
BYPASS_PERMISSION_LOCATION_ALWAYS=1 xcodebuild archive -quiet -workspace ios/Runner.xcworkspace -scheme Runner \
  -configuration Release -destination generic/platform=iOS -archivePath "$archive" \
  COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO

group=$(sed -n 's/.*FC_APP_GROUP = \(.*\);/\1/p' ios/Runner.xcodeproj/project.pbxproj | sort -u)
rights=$(mktemp)
trap 'rm -f "$rights"' EXIT
app=$archive/Products/Applications/Runner.app
# The inner parts first, because the signature of the app covers them.
find "$app" -depth \( -name '*.framework' -o -name '*.dylib' -o -name '*.appex' -o -path "$app" \) |
  while IFS= read -r part; do
    name=$(basename "$part")
    name=${name%.*}
    case $part in
      *.app | *.appex)
        sed "s/\$(FC_APP_GROUP)/$group/" "ios/$name/$name.entitlements" > "$rights"
        # Only Xcode knows the values of its variables, and codesign would take the names of them.
        if grep '[$](' "$rights" >&2; then
          echo "ERROR: $0 does not know this in $name.entitlements" >&2
          exit 1
        fi
        codesign --force --sign - --timestamp=none --entitlements "$rights" "$part"
        ;;
      *) codesign --force --sign - --timestamp=none "$part" ;;
    esac
  done
codesign --verify --deep --strict "$app"
scripts/ci/check-ios-app.sh "$archive"
