#!/usr/bin/env bash
# Generates the Kotlin, Swift and Dart sides of the platform channels.
set -euo pipefail
cd "$(dirname "$0")/.."
rm -f lib/src/*.g.dart
for definition in pigeons/*.dart; do
  dart run pigeon --input "$definition"
done
dart format lib/src/*.g.dart
