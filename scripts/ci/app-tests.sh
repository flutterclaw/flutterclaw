#!/usr/bin/env bash
# Runs one part of the tests of the app, so that several machines share them.
#
#   scripts/ci/app-tests.sh <part> <parts>     the parts count from 1
#
# Each machine compiles only the files it runs. The one in `long` takes as long as a hundred others, so every machine
# runs some of its tests.
set -euo pipefail

part=${1:?usage: app-tests.sh <part> <parts>}
parts=${2:?usage: app-tests.sh <part> <parts>}
long=test/app/access_test.dart

cd "$(dirname "$0")/../.."
[ -f "$long" ] || { echo "$long is gone: name another one, or none" >&2; exit 2; }

files=()
while IFS= read -r file; do files+=("$file"); done < <(
  find test -name '*_test.dart' ! -path "$long" | LC_ALL=C sort |
    awk -v part="$part" -v parts="$parts" 'NR % parts == part - 1'
)

# Both run, so that one push tells everything that is wrong.
failed=0
flutter test --no-pub -r failures-only "${files[@]}" || failed=1
flutter test --no-pub -r failures-only --total-shards "$parts" --shard-index "$((part - 1))" "$long" || failed=1
exit "$failed"
