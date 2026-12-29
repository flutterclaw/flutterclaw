#!/usr/bin/env bash
# Builds what Linux on the iPhone starts with, from sources: the kernel, and the initrd with /init and an empty disk.
# See README.md. Usage: build.sh [directory for downloads and objects]
set -euo pipefail

LINUX=6.18.71
LINUX_SHA256=d11c81147c62c5e79497a5b21c53e157cc76ffca768b677f52d8433664896536
# Compiles /init: its clang comes with musl for RISC-V, which most systems do not have.
ZIG=0.17.1
ZIG_SHA256=ea6cc5d87b033cf0aedfbc8f9549a908cae6c50ac31f1698188fa48a74524b54

here=$(cd "$(dirname "$0")" && pwd)
target=$here/../../packages/fc_native/ios/fc_native/Sources/fc_native/Machine
work=${1:-$here/../../build/iphone_linux}
mkdir -p "$work" "$target"
work=$(cd "$work" && pwd)

for tool in clang ld.lld llvm-objcopy make flex bison bc python3 mke2fs curl xz; do
  command -v "$tool" >/dev/null || { echo "$tool is missing. See README.md." >&2; exit 1; }
done

# Downloads into $work and believes nothing but the hash.
fetch() {
  local url=$1 sha256=$2 file=$work/${1##*/}
  [ -f "$file" ] || { curl -fL --retry 3 -o "$file.part" "$url" && mv "$file.part" "$file"; }
  echo "$sha256  $file" | sha256sum -c --quiet - || { echo "$file is not what it should be." >&2; exit 1; }
}

# The same sources give the same files.
export SOURCE_DATE_EPOCH=0 KBUILD_BUILD_TIMESTAMP='Thu Jan  1 00:00:00 UTC 1970'
export KBUILD_BUILD_USER=flutterclaw KBUILD_BUILD_HOST=flutterclaw LC_ALL=C TZ=UTC

echo "Kernel $LINUX"
fetch "https://cdn.kernel.org/pub/linux/kernel/v${LINUX%%.*}.x/linux-$LINUX.tar.xz" "$LINUX_SHA256"
[ -d "$work/linux-$LINUX" ] || tar -xf "$work/linux-$LINUX.tar.xz" -C "$work"
kernel=(make -s -j"$(nproc)" -C "$work/linux-$LINUX" O="$work/kernel" ARCH=riscv LLVM=1)
mkdir -p "$work/kernel"
"${kernel[@]}" KCONFIG_ALLCONFIG="$here/kernel.config" allnoconfig
# An option that the kernel dropped would only show much later.
while read -r option; do
  grep -qxF "$option" "$work/kernel/.config" || { echo "The kernel does not take $option" >&2; exit 1; }
done < <(grep -E '^CONFIG_' "$here/kernel.config")
"${kernel[@]}" Image
gzip -9n <"$work/kernel/arch/riscv/boot/Image" >"$target/kernel"

echo "Init"
fetch "https://files.pythonhosted.org/packages/59/e3/2a34676370a11c36b7cd04ffb2439c1089c0530cf4b01408c77cf7f8d9c3/ziglang-$ZIG-py3-none-manylinux_2_12_x86_64.manylinux2010_x86_64.musllinux_1_1_x86_64.whl" "$ZIG_SHA256"
[ -d "$work/zig" ] || python3 -I -m zipfile -e "$work"/ziglang-"$ZIG"-*.whl "$work/zig"
chmod +x "$work/zig/ziglang/zig"
ZIG_GLOBAL_CACHE_DIR=$work/zig-cache "$work/zig/ziglang/zig" cc -target riscv64-linux-musl -static -Os -s -std=gnu11 \
  -D_GNU_SOURCE -Wall -Wextra -Werror -o "$work/init" "$here"/init/*.c

echo "Empty disk"
rm -f "$work/ext4"
truncate -s 256M "$work/ext4"
# Without sums over the tables, which cost time and protect nothing in a file of the phone. Empty tables are not written,
# since a new disk consists of zeros.
E2FSPROGS_FAKE_TIME=1 mke2fs -q -F -t ext4 -b 4096 -m 0 -J size=16 \
  -O ^metadata_csum,^metadata_csum_seed,^orphan_file,uninit_bg,resize_inode \
  -U 00000000-0000-4000-8000-000000000001 \
  -E lazy_itable_init=1,lazy_journal_init=1,nodiscard,root_owner=0:0,hash_seed=00000000-0000-4000-8000-000000000002 \
  "$work/ext4"
python3 -I "$here/pack.py" "$work/init" "$work/ext4" "$target/initrd"

ls -l "$target"
