#!/usr/bin/env python3
"""Runs the machine of the iPhone on this computer and checks what it promises, with times.

    check.py [--only NAME ...] [--machine DIRECTORY] [--certificate FILE] [--sanitize] [--work DIRECTORY]

It compiles the engine as it goes into the app, downloads the root file system of Alpine once, installs it with the
packages that the app installs, and then goes through the checks of commands.py and system.py. --certificate adds an
authority for certificates to the guest, for a computer whose way out is a proxy that needs it.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import os
import subprocess
import sys
import tarfile
import tempfile
import time
import traceback
import urllib.request

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import commands  # noqa: E402
import system  # noqa: E402
from machine import Machine  # noqa: E402

FILES = os.path.join(HERE, "../../../packages/fc_native/ios/fc_native/Sources/fc_native/Machine")
ARCHIVE = "https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/riscv64/alpine-minirootfs-3.25.1-riscv64.tar.gz"
ARCHIVE_SHA256 = "a063c755016f21902d3fee36674737e9dffd2008b610eeefe59221512c93cd72"
PACKAGES = (
    "bash coreutils findutils grep sed gawk diffutils tar gzip xz unzip curl ca-certificates git ripgrep python3 jq "
    "procps-ng tzdata"
).split()


class World:
    """What all checks share: the program, its files and a machine with an installed system."""

    def __init__(self, work: str, files: str, program: str, archive: str):
        self.work = work
        self.kernel = os.path.join(files, "kernel")
        self.initrd = os.path.join(files, "initrd")
        self.disk = os.path.join(work, "disk.img")
        self.program = program
        self.archive = archive
        self.packages = PACKAGES
        self.machine: Machine | None = None

    def get(self) -> Machine:
        """The machine, started when it is not running."""
        if self.machine is None:
            self.machine = Machine(self.program)
            self.machine.start(self.kernel, self.initrd, self.disk)
        return self.machine

    def drop(self) -> None:
        if self.machine is not None:
            self.machine.close()
            self.machine = None

    def folder(self, name: str) -> str:
        path = os.path.join(self.work, name)
        os.makedirs(path, exist_ok=True)
        return path


def fetch_archive(work: str, certificate: str | None) -> str:
    path = os.path.join(work, os.path.basename(ARCHIVE))
    if not os.path.exists(path):
        with urllib.request.urlopen(ARCHIVE) as answer, open(path + ".part", "wb") as file:
            file.write(answer.read())
        os.replace(path + ".part", path)
    with open(path, "rb") as file:
        found = hashlib.sha256(file.read()).hexdigest()
    if found != ARCHIVE_SHA256:
        raise SystemExit(f"{path} has the SHA-256 {found}")
    return path if certificate is None else add_certificate(path, certificate, os.path.join(work, "with-ca.tar"))


def add_certificate(archive: str, certificate: str, target: str) -> str:
    with open(certificate, "rb") as file:
        extra = file.read()
    with tarfile.open(archive) as source, tarfile.open(target, "w", format=tarfile.USTAR_FORMAT) as result:
        for member in source:
            content = source.extractfile(member).read() if member.isreg() else None  # type: ignore[union-attr]
            if content is not None and member.name.endswith("etc/ssl/certs/ca-certificates.crt"):
                content += b"\n" + extra
                member.size = len(content)
            result.addfile(member, None if content is None else io.BytesIO(content))
        # Where the package ca-certificates looks for the authorities of a computer.
        member = tarfile.TarInfo("usr/local/share/ca-certificates/check.crt")
        member.size = len(extra)
        result.addfile(member, io.BytesIO(extra))
    return target


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--only", nargs="*", default=[], help="names of checks, or parts of them")
    parser.add_argument("--machine", default=FILES, help="the directory with kernel and initrd")
    parser.add_argument("--work", help="a directory to keep: disk, archive and program")
    parser.add_argument("--certificate", help="an authority that the guest shall trust")
    parser.add_argument("--sanitize", action="store_true", help="compile with -fsanitize=address,undefined")
    parser.add_argument("--program", help="one that was compiled already, in another way than build.sh does")
    options = parser.parse_args()
    work = options.work or tempfile.mkdtemp(prefix="iphone-linux-")
    os.makedirs(work, exist_ok=True)
    program = options.program or os.path.join(work, "vm-checked" if options.sanitize else "vm")
    extra = ["-fsanitize=address,undefined", "-fno-sanitize-recover=undefined"] if options.sanitize else []
    if options.program is None:
        subprocess.run([os.path.join(HERE, "build.sh"), program, *extra], check=True)
    world = World(work, options.machine, program, fetch_archive(work, options.certificate))
    world.is_slow = options.sanitize

    checks = [*system.BEFORE, *commands.CHECKS, *system.AFTER]
    # Nothing works without a system on the disk.
    wanted = [
        check
        for check in checks
        if not options.only
        or any(part in check.__name__ for part in options.only)
        or (check is system.installs and not os.path.exists(world.disk))
    ]
    failed = 0
    for check in wanted:
        begun = time.monotonic()
        try:
            words = check(world) or ""
            print(f"ok      {check.__name__:28} {time.monotonic() - begun:7.2f} s  {words}", flush=True)
        except Exception as error:
            failed += 1
            print(f"FAILED  {check.__name__:28} {time.monotonic() - begun:7.2f} s  {error}", flush=True)
            if not isinstance(error, AssertionError):
                traceback.print_exc()
            if world.machine is not None:
                print("        " + "\n        ".join(world.machine.notes[-8:]), flush=True)
            # The next one gets a machine that this one did not spoil.
            world.drop()
    world.drop()
    print(f"{len(wanted) - failed} of {len(wanted)} checks passed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
