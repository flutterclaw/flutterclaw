#!/usr/bin/env bash
# Builds PRoot, which runs the Linux programs of the sandbox, for every kind of phone, and puts it
# where only the edition `full` takes it from: android/app/src/full/jniLibs.
#
#   scripts/build-proot.sh
#
# The sources are pinned below, and nothing in them is changed. On Linux and with the NDK of the
# app the result is byte for byte what the repository holds, so `git status` shows no difference.
# After a change of the sources, run scripts/ci/sandbox-conformance.sh.
#
# Needs git, make, curl, shasum and the Android NDK. ANDROID_NDK_HOME can say where that is.
set -euo pipefail

# Nothing older: there, a hard link that fails moves files of the app, see SandboxBoundaryTest.
proot_url=https://github.com/termux/proot
proot_commit=60df4f2af2497ca365502827ac1b43cbc459380c
talloc=talloc-2.4.2
talloc_sha256=85ecf9e465e20f98f9950a52e9a411e14320bc555fa257d87697b7e7a9b1d8a6
# The one that Flutter chooses for the app.
ndk_version=28.2.13676358
# The oldest Android that the app supports.
api=26

root=$(cd "$(dirname "$0")/.." && pwd)
work=$root/.proot-build
libraries=$root/android/app/src/full/jniLibs

fail() {
  echo "$*" >&2
  exit 1
}

find_ndk() {
  local place
  for place in "${ANDROID_NDK_HOME:-}" "${NDK_HOME:-}" "${ANDROID_HOME:-}/ndk/$ndk_version" \
    "$HOME/Library/Android/sdk/ndk/$ndk_version" "$HOME/Android/Sdk/ndk/$ndk_version"; do
    if [ -d "$place/toolchains" ]; then
      echo "$place"
      return
    fi
  done
  fail "There is no NDK $ndk_version, and ANDROID_NDK_HOME does not name another"
}

fetch_sources() {
  # The commit is a checksum of all files, and git verifies it.
  git -c init.defaultBranch=main init --quiet "$work/proot"
  git -C "$work/proot" fetch --quiet --depth=1 "$proot_url" "$proot_commit"
  git -C "$work/proot" checkout --quiet "$proot_commit"

  local archive=$work/$talloc.tar.gz
  if [ ! -f "$archive" ]; then
    curl -fsSL -o "$archive" "https://www.samba.org/ftp/talloc/$talloc.tar.gz"
  fi
  if ! echo "$talloc_sha256  $archive" | shasum -a 256 -c - > /dev/null; then
    rm "$archive"
    fail "$talloc.tar.gz is not what it was, and has been deleted"
  fi
  rm -rf "${work:?}/$talloc"
  tar xzf "$archive" -C "$work"
}

# The two headers that the build system of talloc would generate.
write_talloc_headers() {
  mkdir -p "$1"
  cat > "$1/config.h" << 'END'
#define HAVE_CONSTRUCTOR_ATTRIBUTE 1
#define HAVE_DESTRUCTOR_ATTRIBUTE 1
#define HAVE_VA_COPY 1
#define HAVE_UNISTD_H 1
#define HAVE_STRING_H 1
#define HAVE_STRINGS_H 1
#define HAVE_STDINT_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_STDBOOL_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_ERRNO_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STDIO_H 1
#define HAVE_STRERROR 1
#define HAVE_MMAP 1
#define _GNU_SOURCE 1
#define __STDC_WANT_LIB_EXT1__ 1
END
  cat > "$1/replace.h" << 'END'
#pragma once
#include "config.h"
#include <errno.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/types.h>
#include <unistd.h>
#ifndef MIN
#define MIN(a,b) ((a)<(b)?(a):(b))
#endif
#ifndef discard_const_p
#define discard_const_p(type, ptr) ((type *)(ptr))
#endif
END
}

build_talloc() {
  local prefix=$1
  mkdir -p "$prefix/include" "$prefix/lib"
  write_talloc_headers "$prefix/generated"
  # From here, because messages of talloc hold the path of its source as it was given.
  (cd "$work" && "$cc" -c -O2 -I"$prefix/generated" -I"$talloc" \
    -DTALLOC_BUILD_VERSION_MAJOR=2 -DTALLOC_BUILD_VERSION_MINOR=4 -DTALLOC_BUILD_VERSION_RELEASE=2 \
    "$talloc/talloc.c" -o "$prefix/talloc.o")
  "$tools/llvm-ar" rcs "$prefix/lib/libtalloc.a" "$prefix/talloc.o"
  cp "$work/$talloc/talloc.h" "$prefix/include/"
}

address_in_loader() {
  "$tools/llvm-readelf" -sW loader/loader | sed -n "s/^ *[0-9]*: *\([0-9a-f]*\) .* $1\$/\1/p"
}

# The loader is a tiny program that PRoot puts into each process it starts. The makefile of PRoot
# builds one for 32-bit programs too, which the system of the sandbox does not have.
build_loader() {
  local flags="-D_FILE_OFFSET_BITS=64 -D_GNU_SOURCE -I. -Wall -Wno-inline-asm -O2 -fPIC -ffreestanding"
  # shellcheck disable=SC2086
  "$cc" $flags -c loader/loader.c -o loader/loader.o
  # shellcheck disable=SC2086
  "$cc" $flags -c loader/assembly.S -o loader/assembly.o
  "$cc" -o loader/loader loader/loader.o loader/assembly.o -static -nostdlib \
    "-Wl,--build-id=none,-Ttext=$1,--rosegment,-z,noexecstack"
  touch loader/loader-m32

  # Some 64-bit phones do not let PRoot write into other processes, and it then calls a function
  # of the loader. PRoot asks awk where that is, but only GNU awk can do it.
  if [ "$abi" = arm64-v8a ]; then
    local offset=$((16#$(address_in_loader pokedata_workaround) - 16#$(address_in_loader _start)))
    printf '#include <unistd.h>\nconst ssize_t offset_to_pokedata_workaround=%d;\n' "$offset" \
      > loader/loader-info.c
  fi
}

# No name of a directory of this computer gets into the result. GIT=true, because PRoot would take
# the version of this repository for its own. The app always says where the loader is, so the place
# that is compiled into PRoot has no meaning.
build_proot() {
  local prefix=$1
  CFLAGS="-Wall -O2" make -j4 \
    CC="$cc" LD="$cc" STRIP="$tools/llvm-strip" \
    OBJCOPY="$tools/llvm-objcopy" OBJDUMP="$tools/llvm-objdump" \
    CPPFLAGS="-D_FILE_OFFSET_BITS=64 -D_GNU_SOURCE -I. -I$prefix/include -ffile-prefix-map=$root=." \
    LDFLAGS="-L$prefix/lib -ltalloc -static" \
    PROOT_UNBUNDLE_LOADER=/loader GIT=true proot
}

build() {
  local directory=$work/$abi
  rm -rf "$directory"
  mkdir -p "$directory" "$libraries/$abi"
  build_talloc "$directory/prefix"
  # PRoot can only be built next to its sources.
  cp -R "$work/proot/src" "$directory/src"
  (
    cd "$directory/src"
    build_loader "$1"
    build_proot "$directory/prefix"
  ) > "$directory/log" 2>&1 || {
    tail -n 30 "$directory/log" >&2
    fail "PRoot for $abi could not be built"
  }
  "$tools/llvm-strip" -o "$libraries/$abi/libproot.so" "$directory/src/proot"
  "$tools/llvm-strip" -o "$libraries/$abi/libproot-loader.so" "$directory/src/loader/loader"
}

ndk=$(find_ndk)
revision=$(sed -n 's/^Pkg.Revision *= *//p' "$ndk/source.properties")
if [ "$revision" != "$ndk_version" ]; then
  echo "This is NDK $revision, not $ndk_version, so the result will differ" >&2
fi
if [ "$(uname -s)" = Darwin ]; then host=darwin-x86_64; else host=linux-x86_64; fi
tools=$ndk/toolchains/llvm/prebuilt/$host/bin

fetch_sources
for abi in arm64-v8a armeabi-v7a x86_64; do
  case $abi in
    arm64-v8a) target=aarch64-linux-android loader_address=0x2000000000 ;;
    armeabi-v7a) target=armv7a-linux-androideabi loader_address=0x20000000 ;;
    x86_64) target=x86_64-linux-android loader_address=0x600000000000 ;;
  esac
  cc=$tools/$target$api-clang
  build "$loader_address"
done
cd "$libraries"
shasum -a 256 */*.so
