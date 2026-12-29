#!/usr/bin/env python3
"""Packs what the kernel starts with: /init, and an empty file system as the pieces of it that are not zero."""

import gzip
import struct
import sys

BLOCK = 4096


def pieces(image: bytes) -> bytes:
    """Offset and size as 64 bit numbers, then the bytes, for each run of blocks that are not empty."""
    packed = bytearray()
    start = None
    for at in range(0, len(image) + BLOCK, BLOCK):
        is_used = any(image[at : at + BLOCK])
        if is_used and start is None:
            start = at
        if not is_used and start is not None:
            packed += struct.pack("<QQ", start, at - start) + image[start:at]
            start = None
    return bytes(packed)


def cpio(files: list[tuple[str, int, bytes]]) -> bytes:
    """The format `newc`, in which everything belongs to root and is from 1970."""
    archive = bytearray()
    for number, (name, mode, content) in enumerate([*files, ("TRAILER!!!", 0, b"")], start=1):
        fields = [number, mode, 0, 0, 1, 0, len(content), 0, 0, 0, 0, len(name) + 1, 0]
        archive += b"070701" + b"".join(b"%08X" % field for field in fields) + name.encode() + b"\0"
        archive += b"\0" * (-len(archive) % 4) + content
        archive += b"\0" * (-len(archive) % 4)
    return bytes(archive)


def main() -> None:
    init, template, target = sys.argv[1:]
    with open(init, "rb") as file:
        program = file.read()
    with open(template, "rb") as file:
        file_system = pieces(file.read())
    archive = cpio([("init", 0o100755, program), ("ext4", 0o100644, file_system)])
    with open(target, "wb") as file:
        file.write(gzip.compress(archive, 9, mtime=0))


main()
