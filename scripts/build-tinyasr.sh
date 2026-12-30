#!/usr/bin/env bash
# Builds TinyASR, which turns speech into text inside the app, for every kind of phone, and puts it
# where fc_native takes it from. The models are not part of it: the app downloads the one for the
# language of the user, see lib/device/speech/tinyasr/packs.dart.
#
#   scripts/build-tinyasr.sh
#
# The sources are pinned below, and nothing in them is changed. Works on Linux and on a Mac; Xcode is
# not needed, because the library for iOS is static and has no dependencies.
# After a change of the sources, run packages/fc_native/test/real_ear_test.dart, see there.
#
# Needs git, rustup, python3 and the Android NDK. ANDROID_NDK_HOME can say where that is.
set -euo pipefail

tinyasr_url=https://github.com/dkaraush/tinyasr
tinyasr_commit=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
rust=1.100.1
# The one that Flutter chooses for the app.
ndk_version=28.2.13676358
# The oldest systems that fc_native supports.
api=26
export IPHONEOS_DEPLOYMENT_TARGET=15.0

root=$(cd "$(dirname "$0")/.." && pwd)
work=$root/.tinyasr-build
native=$root/packages/fc_native
libraries=$native/android/src/main/jniLibs
framework=$native/ios/fc_native/TinyAsr.xcframework
export CARGO_TARGET_DIR=$work/target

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
  # The commit is a checksum of all files, and git verifies it. The models in it are left out.
  git -c init.defaultBranch=main init --quiet "$work/tinyasr"
  git -C "$work/tinyasr" sparse-checkout set --no-cone '/src/' '/include/' '/Cargo.toml' '/LICENSE' '/README.md'
  git -C "$work/tinyasr" remote add origin "$tinyasr_url" 2> /dev/null || true
  git -C "$work/tinyasr" fetch --quiet --depth=1 --filter=blob:none origin "$tinyasr_commit"
  git -C "$work/tinyasr" checkout --quiet "$tinyasr_commit"
}

# The kind of processor, the kind of library, and what else the compiler is told.
compile() {
  local target=$1 kind=$2
  shift 2
  (cd "$work/tinyasr" && cargo "+$rust" rustc --quiet --release --features c-api \
    --target "$target" --crate-type "$kind" -- \
    --remap-path-prefix "$work/tinyasr=tinyasr" "$@")
}

build_android() {
  local abi=$1 target=$2 cc=$3
  shift 3
  compile "$target" cdylib -C "linker=$tools/$cc$api-clang" -C strip=symbols \
    -C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-soname,libtinyasr.so "$@"
  mkdir -p "$libraries/$abi"
  cp "$CARGO_TARGET_DIR/$target/release/libtinyasr.so" "$libraries/$abi/"
}

build_ios() {
  compile "$1" staticlib
  # Rust leaves its intermediate code in there, which half fills the file and which no linker needs.
  "$tools/llvm-objcopy" --strip-debug \
    --remove-section=__LLVM,__bitcode --remove-section=__LLVM,__cmdline \
    "$CARGO_TARGET_DIR/$1/release/libtinyasr.a" "$work/$1.a"
}

# What `lipo -create` does, which only a Mac has: that of the NDK does not read what a newer LLVM wrote.
join_simulators() {
  python3 - "$1" "$2" "$3" << 'END'
import struct, sys

arm, intel, result = sys.argv[1:]
ALIGNMENT = 14
parts = [(0x0100000C, 0, open(arm, "rb").read()), (0x01000007, 3, open(intel, "rb").read())]
head = struct.pack(">II", 0xCAFEBABE, len(parts))
body = b""
place = 1 << ALIGNMENT
for processor, kind, content in parts:
    head += struct.pack(">IIIII", processor, kind, place, len(content), ALIGNMENT)
    padded = -(-len(content) >> ALIGNMENT) << ALIGNMENT
    body += content.ljust(padded, b"\0")
    place += padded
open(result, "wb").write(head.ljust(1 << ALIGNMENT, b"\0") + body)
END
}

pack_ios() {
  rm -rf "$framework"
  mkdir -p "$framework/ios-arm64" "$framework/ios-arm64_x86_64-simulator"
  cp "$work/aarch64-apple-ios.a" "$framework/ios-arm64/libtinyasr.a"
  join_simulators "$work/aarch64-apple-ios-sim.a" "$work/x86_64-apple-ios.a" \
    "$framework/ios-arm64_x86_64-simulator/libtinyasr.a"
  cat > "$framework/Info.plist" << 'END'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>BinaryPath</key>
			<string>libtinyasr.a</string>
			<key>LibraryIdentifier</key>
			<string>ios-arm64</string>
			<key>LibraryPath</key>
			<string>libtinyasr.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>ios</string>
		</dict>
		<dict>
			<key>BinaryPath</key>
			<string>libtinyasr.a</string>
			<key>LibraryIdentifier</key>
			<string>ios-arm64_x86_64-simulator</string>
			<key>LibraryPath</key>
			<string>libtinyasr.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
				<string>x86_64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>ios</string>
			<key>SupportedPlatformVariant</key>
			<string>simulator</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
END
}

ndk=$(find_ndk)
if [ "$(uname -s)" = Darwin ]; then host=darwin-x86_64; else host=linux-x86_64; fi
tools=$ndk/toolchains/llvm/prebuilt/$host/bin

rustup toolchain install "$rust" --profile minimal --no-self-update \
  -t aarch64-linux-android,armv7-linux-androideabi,x86_64-linux-android \
  -t aarch64-apple-ios,aarch64-apple-ios-sim,x86_64-apple-ios
fetch_sources
# For the test on this computer.
(cd "$work/tinyasr" && cargo "+$rust" rustc --quiet --release --features c-api --crate-type cdylib)
mkdir -p "$work/host"
cp "$CARGO_TARGET_DIR"/release/libtinyasr.* "$work/host/"
build_android arm64-v8a aarch64-linux-android aarch64-linux-android
# Every phone with Android 8 has NEON, but Rust does not count on it.
build_android armeabi-v7a armv7-linux-androideabi armv7a-linux-androideabi -C target-feature=+neon
build_android x86_64 x86_64-linux-android x86_64-linux-android
for target in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do build_ios "$target"; done
pack_ios
cp "$work/tinyasr/include/tinyasr.h" "$native/ios/fc_native/Sources/FcEar/tinyasr.h"
cd "$native"
shasum -a 256 android/src/main/jniLibs/*/libtinyasr.so ios/fc_native/TinyAsr.xcframework/*/*.a
