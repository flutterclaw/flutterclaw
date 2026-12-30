#!/usr/bin/env bash
# Makes the newest finished Xcode on this Mac the one in use.
set -euo pipefail

newest=$(for xcode in /Applications/Xcode*.app; do
  # The bash of a Mac does not understand `case` in here.
  if [[ $xcode == *[Bb]eta* ]]; then continue; fi
  echo "$(defaults read "$xcode/Contents/version" CFBundleShortVersionString) $xcode"
done | sort -V | tail -n 1 | cut -d' ' -f2-)
sudo xcode-select --switch "$newest"
xcodebuild -version
