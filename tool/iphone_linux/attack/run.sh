#!/usr/bin/env bash
# Compiles files.c with the file server of the engine and lets it try everything. Usage: run.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
machine=$here/../../../packages/fc_native/ios/fc_native/Sources/FcVm/machine
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"${CC:-clang}" -std=gnu11 -D_GNU_SOURCE -g -Wall -Wextra -Wno-unused-parameter \
  -fsanitize=address,undefined -fno-sanitize-recover=undefined -o "$work/files" \
  "$here/files.c" "$machine"/{nine,tree,requests,changes,pieces,descriptors}.c -lpthread
mkdir "$work/place"
"$work/files" "$work/place"
