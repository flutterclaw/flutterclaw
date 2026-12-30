#!/usr/bin/env bash
# Makes the newest finished Xcode on this Mac the one in use.
set -euo pipefail

# The bash of macOS needs the first parenthesis of the pattern below, or it takes the second one for the end
# of the command.
newest=$(for xcode in /Applications/Xcode*.app; do
  case $xcode in (*[Bb]eta*) continue ;; esac
  echo "$(defaults read "$xcode/Contents/version" CFBundleShortVersionString) $xcode"
done | sort -V | tail -n 1 | cut -d' ' -f2-)
sudo xcode-select --switch "$newest"
xcodebuild -version
