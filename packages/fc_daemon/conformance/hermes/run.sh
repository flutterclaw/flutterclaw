#!/usr/bin/env bash
# run.sh [script...]: runs the given scripts, or all of them, one after the other.
#
#   HERMES_LAB  folder with src (a built checkout of Hermes) and venv (its Python)
#   DAEMON      the daemon; built from the working tree when not set
#   OUT         where logs, screenshots and results go
#   TARGET      hermes: runs against a real Hermes gateway, to compare
#   MCP_CLIENT  folder in which npm installed @modelcontextprotocol/client
#   MCP_SDK     folder with the Python package mcp, when venv does not have it
#   MOBILE_PLUGIN  the folder of the Hermes plugin hermes-mobile-app-connector, for live.mts
#   PROGRAMS    names of programs, such as "device machine": live.mts runs only these
#   ONLY        a regular expression: runs only the features that match
set -eu
here=$(cd "$(dirname "$0")" && pwd)
lab=${HERMES_LAB:-/home/user/lab/hermes}
export HERMES_SRC=${HERMES_SRC:-$lab/src} HERMES_VENV=${HERMES_VENV:-$lab/venv}
export OUT=${OUT:-$(mktemp -d)}
mkdir -p "$OUT"
if [ -z "${DAEMON:-}" ]; then
  (cd "$here/../.." && dart build cli -o "$OUT/build")
  DAEMON=$OUT/build/bundle/bin/flutterclaw
fi
export DAEMON
# The dart of Flutter is a script that asks git, which refuses without a home.
dart=$(command -v dart || true)
[ -z "$dart" ] || [ ! -x "$(dirname "$dart")/cache/dart-sdk/bin/dart" ] || dart=$(dirname "$dart")/cache/dart-sdk/bin/dart
mobile=$lab/home/plugins/hermes-mobile-app-connector
[ -d "$mobile" ] || mobile=
# What a program tries to reach outside is refused at once. See also alone.py.
# The environment is a new one, because Hermes sends all of it to the gateway.
nothing=http://127.0.0.1:9 here_only=127.0.0.1,localhost,::1,192.168.1.20
clean=(env -i "PATH=$HERMES_VENV/bin:$PATH" "HOME=$OUT" LANG=C.UTF-8 "TMPDIR=${TMPDIR:-/tmp}"
  "OUT=$OUT" "DAEMON=$DAEMON" "HERMES_SRC=$HERMES_SRC" "HERMES_VENV=$HERMES_VENV" "ONLY=${ONLY:-}" "PROGRAMS=${PROGRAMS:-}" "TARGET=${TARGET:-phone}" "LONG_CUT=${LONG_CUT:-600}" "MCP_CLIENT=${MCP_CLIENT:-/opt/node-tools}" "MCP_SDK=${MCP_SDK:-}" "MOBILE_PLUGIN=${MOBILE_PLUGIN:-$mobile}" "DART=$dart" "PUB_CACHE=${PUB_CACHE:-$HOME/.pub-cache}"
  "HTTP_PROXY=$nothing" "HTTPS_PROXY=$nothing" "http_proxy=$nothing" "https_proxy=$nothing" "NO_PROXY=$here_only" "no_proxy=$here_only")
[ $# -gt 0 ] || set -- client terminal cli peers mcp guides live webapp desktop together
failed=0
for script in "$@"; do
  echo "== $script"
  "${clean[@]}" python3 -I "$here/alone.py" "$HERMES_SRC/ui-tui/node_modules/.bin/tsx" "$here/$script.mts" || failed=1
done
echo "Results: $OUT/results.jsonl"
exit $failed
