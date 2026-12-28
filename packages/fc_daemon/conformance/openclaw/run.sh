#!/usr/bin/env bash
# run.sh [scenario...]: runs the given scenarios, or all of them, one after the other.
#
#   OPENCLAW_LAB        folder with the official package, Node and the terminal (see README.md)
#   FLUTTERCLAW_BUNDLE  the built daemon; built from the working tree when not set
#   CONFORMANCE_WORK    where homes, logs, screenshots and results go
#   CONFORMANCE_PATIENCE  waits that many times longer, for a computer that is busy
#   PLAYWRIGHT_PACKAGE  package.json of an installed Playwright with Chromium
#   IDLE_MINUTES        how long the scenario `idle` does nothing; 10.5 when not set
#   OLD_CLIENTS         older releases for `versions`: folders of `npm install -g --prefix`, with : between
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export OPENCLAW_LAB=${OPENCLAW_LAB:-/home/user/lab/openclaw}
export CONFORMANCE_WORK=${CONFORMANCE_WORK:-$(mktemp -d)}
mkdir -p "$CONFORMANCE_WORK/tmp"
# The dart of Flutter is a script that asks git, which refuses without a home.
dart=$(command -v dart)
sdk=$(dirname "$dart")/cache/dart-sdk/bin
[ ! -x "$sdk/dart" ] || export PATH=$sdk:$PATH
if [ -z "${FLUTTERCLAW_BUNDLE:-}" ]; then
  (cd "$here/../.." && dart build cli -t bin/flutterclaw.dart -o "$CONFORMANCE_WORK/build")
  export FLUTTERCLAW_BUNDLE=$CONFORMANCE_WORK/build/bundle
fi
export PATH=$OPENCLAW_LAB/node24/bin:$PATH TMPDIR=$CONFORMANCE_WORK/tmp
[ $# -gt 0 ] || set -- cli tui control_ui pairing node versions gateway page idle
failed=0
cd "$here"
for scenario in "$@"; do
  echo "== $scenario"
  python3 -I lan.py node "$scenario.mjs" || failed=1
done
echo "Results: $CONFORMANCE_WORK/results.jsonl, screenshots: $CONFORMANCE_WORK/shots"
exit $failed
