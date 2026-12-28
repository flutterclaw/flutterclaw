#!/usr/bin/env bash
# Runs commands in the sandbox of the app on this computer: the PRoot for x86_64, a real Alpine
# and the native helper, driven by the same Kotlin code as on a phone. Shows that commands work
# and that they do not get out.
#
#   scripts/ci/sandbox-conformance.sh
#
# Downloads the system image and its packages once, into FC_SANDBOX_CACHE. Needs Linux on x86_64,
# a JDK, a C++ compiler and the Android SDK.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
cache=${FC_SANDBOX_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/flutterclaw/sandbox}
native=$root/packages/fc_native/android
if [ "$(uname -sm)" != 'Linux x86_64' ]; then
  echo "Needs Linux on x86_64" >&2
  exit 2
fi
mkdir -p "$cache"

java_home=${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")}
"${CXX:-c++}" -std=c++17 -Wall -Wextra -Werror -fno-exceptions -fno-rtti -shared -fPIC \
  -I "$java_home/include" -I "$java_home/include/linux" \
  "$native"/src/main/cpp/*.cpp -o "$cache/libfcproc.so" -lutil

cd "$root/android"
./gradlew --console=plain :fc_native:testDebugUnitTest --tests '*.sandbox.*' \
  "-Pfcproc.library=$cache/libfcproc.so" \
  "-Pfc.sandbox.directory=$cache/lab" \
  "-Pfc.sandbox.proot=$root/android/app/src/full/jniLibs/x86_64" "$@"

reports=$root/build/fc_native/test-results/testDebugUnitTest
for suite in SandboxConformanceTest SandboxBoundaryTest SandboxStressTest; do
  report=$reports/TEST-ai.flutterclaw.fc_native.sandbox.$suite.xml
  # Without the lab the tests are skipped, which must not look like success.
  if ! grep -q 'skipped="0"' "$report"; then
    echo "$suite did not run" >&2
    exit 1
  fi
  grep -o '<testsuite [^>]*' "$report"
done
