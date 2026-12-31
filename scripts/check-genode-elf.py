#!/usr/bin/env python3
"""Verify that a native Genode ELF requests ld.lib.so, has no Linux libc.so.6,
and resolves 100% of its strong dynamic symbols against the Sculpt OS depot."""

import glob
import subprocess
import sys

GENODE_RUNTIME_LIBS = [
    "base-hw-pc/*/ld.lib.so",
    "libc/*/libc.lib.so",
    "libc/*/libm.lib.so",
    "posix/*/posix.lib.so",
    "stdcxx/*/stdcxx.lib.so",
    "qt6_component/*/qt6_component.lib.so",
    "qt6_base/*/libQt6Core.lib.so",
    "qt6_base/*/libQt6Gui.lib.so",
    "qt6_base/*/libQt6Widgets.lib.so",
    "openssl-minimal/*/libssl-minimal.lib.so",
    "openssl-minimal/*/libcrypto-minimal.lib.so",
    "curl-minimal/*/curl-minimal.lib.so",
    "libarchive/*/libarchive.lib.so",
    "liblzma/*/liblzma.lib.so",
    "zlib/*/zlib.lib.so",
    "vfs/*/vfs.lib.so",
    "mesa-minimal/*/mesa-minimal.lib.so",
]


def main():
    if len(sys.argv) != 3:
        sys.exit(f"Usage: {sys.argv[0]} <genode-elf> <depot-bin-x86_64-dir>")
    bin_path, depot = sys.argv[1], sys.argv[2]

    elf_info = subprocess.check_output(["readelf", "-l", "-d", bin_path], text=True)
    is_shared_lib = bin_path.endswith(".lib.so")
    if "libc.so.6" in elf_info:
        sys.exit(f"ERROR: Linux libc.so.6 leaked into {bin_path}!")
    if is_shared_lib:
        if "Library soname:" not in elf_info:
            sys.exit(f"ERROR: shared library {bin_path} is missing DT_SONAME!")
        if "Shared library: [ld.lib.so]" not in elf_info:
            sys.exit(f"ERROR: shared library {bin_path} does not link Genode ld.lib.so!")
    else:
        if "Requesting program interpreter: ld.lib.so" not in elf_info:
            sys.exit(f"ERROR: {bin_path} does not request Genode ld.lib.so!")
        if "posix.lib.so" not in elf_info and "qt6_component.lib.so" not in elf_info:
            sys.exit(
                f"ERROR: {bin_path} links neither posix.lib.so nor qt6_component.lib.so "
                "(missing Genode Libc::Component::construct entry point)!"
            )

    defined = set()
    for pat in GENODE_RUNTIME_LIBS:
        matches = glob.glob(f"{depot}/{pat}")
        if not matches:
            sys.exit(f"ERROR: missing Genode runtime library matching {pat}")
        out = subprocess.check_output(["nm", "-D", "--defined-only", matches[0]], text=True)
        for line in out.splitlines():
            parts = line.split()
            if len(parts) >= 3:
                defined.add(parts[2].split("@")[0])

    missing = []
    undef_out = subprocess.check_output(["nm", "-D", "-u", bin_path], text=True)
    for line in undef_out.splitlines():
        parts = line.split()
        if not parts or parts[0] == "w":
            continue
        sym = parts[-1].split("@")[0]
        if sym not in defined:
            missing.append(sym)

    if missing:
        sys.exit(f"ERROR: unresolved symbols in {bin_path}: {missing[:20]}")

    print(f"OK: {bin_path} requests ld.lib.so, 0 Linux deps, 0 unresolved across {len(defined)} Genode symbols")


if __name__ == "__main__":
    main()
