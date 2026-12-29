#!/usr/bin/env bash
# Compiles the engine and vm.c for this computer. Usage: build.sh <target> [more options for the compiler]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source=$here/../../../packages/fc_native/ios/fc_native/Sources/FcVm
target=$1
shift
mapfile -t files < <(find "$source" -name '*.c' | sort)
"${CC:-clang}" -std=gnu11 -D_GNU_SOURCE -O3 -g -Wall -Wextra -Wno-unused-parameter -Wno-unused-function \
  -Wl,--wrap=connect -Wl,--wrap=getaddrinfo -Wl,--wrap=clock_gettime \
  -I "$source/include" "$@" -o "$target" "$here"/*.c "${files[@]}" -lz -lm -lpthread
