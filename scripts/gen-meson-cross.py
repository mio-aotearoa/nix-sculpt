#!/usr/bin/env python3
"""Generate a Meson cross-compilation file and Genode compiler wrappers targeting x86_64."""

import os
import shlex
import stat
import sys


def mlist(xs):
    return "[" + ", ".join(repr(x) for x in xs) + "]"


def write_wrapper(path, real_bin, bash_bin, gcc_inc, gcc_inc_fixed):
    script = f"""#!{bash_bin}
args=()
for a in "$@"; do
  if [ "$a" = "-pthread" ] || [ "$a" = "-lz" ]; then
    continue
  fi
  args+=("$a")
done
exec "{real_bin}" "${{args[@]}}" -isystem "{gcc_inc}" -isystem "{gcc_inc_fixed}"
"""
    with open(path, "w") as f:
        f.write(script)
    os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def main():
    if len(sys.argv) != 5:
        sys.exit(f"Usage: {sys.argv[0]} <out.ini> <genode-libs-dir> <sysroot-dir> <bash-bin>")
    out_path, lib_dir, sysroot, bash_bin = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]

    wrap_dir = os.path.dirname(out_path)
    cc_wrap = os.path.join(wrap_dir, "genode-cc-wrap")
    cxx_wrap = os.path.join(wrap_dir, "genode-cxx-wrap")
    gcc_inc = os.environ["GENODE_GCC_INC"]
    gcc_inc_fixed = os.environ["GENODE_GCC_INC_FIXED"]
    write_wrapper(cc_wrap, os.environ["GENODE_CC"], bash_bin, gcc_inc, gcc_inc_fixed)
    write_wrapper(cxx_wrap, os.environ["GENODE_CXX"], bash_bin, gcc_inc, gcc_inc_fixed)

    common = shlex.split(os.environ["GENODE_COMMON_FLAGS"])
    extra_inc = [
        "-isystem",
        f"{os.environ['GENODE_OPENSSL_API']}/include",
        "-isystem",
        f"{os.environ['GENODE_ZLIB_API']}/include",
        "-isystem",
        f"{sysroot}/include",
    ]
    c_inc = shlex.split(os.environ["GENODE_C_INC"]) + extra_inc
    cxx_inc = shlex.split(os.environ["GENODE_CXX_INC"]) + extra_inc

    c_args = common + c_inc
    cpp_args = common + cxx_inc

    link_args = [
        "-m64",
        "-nostdlib",
        "-Wl,-Ttext=0x01000000",
        "-Wl,--gc-sections",
        "-Wl,--allow-shlib-undefined",
        "-Wl,--dynamic-linker=ld.lib.so",
        "-Wl,--eh-frame-hdr",
        f"-Wl,-rpath-link={lib_dir}",
        "-Wl,-T",
        os.environ["GENODE_DYN_LD"],
        f"-Wl,--dynamic-list={os.environ['GENODE_DYN_DL']}",
        f"-L{lib_dir}",
        f"-L{sysroot}/lib",
        "-Wl,--start-group",
        "-l:zlib.lib.so",
        "-l:liblzma.lib.so",
        "-l:libarchive.lib.so",
        "-l:curl-minimal.lib.so",
        "-l:libssl-minimal.lib.so",
        "-l:libcrypto-minimal.lib.so",
        "-Wl,--no-as-needed",
        "-l:posix.lib.so",
        "-Wl,--as-needed",
        "-l:libc.lib.so",
        "-l:libm.lib.so",
        "-l:stdcxx.lib.so",
        "-l:ld.lib.so",
        os.environ["GENODE_LIBGCC"],
        "-Wl,--end-group",
    ]

    content = f"""[binaries]
c = '{cc_wrap}'
cpp = '{cxx_wrap}'
ar = '{os.environ["GENODE_AR"]}'
strip = '{os.environ["GENODE_STRIP"]}'
pkg-config = 'pkg-config'

[built-in options]
c_args = {mlist(c_args)}
cpp_args = {mlist(cpp_args)}
c_link_args = {mlist(link_args)}
cpp_link_args = {mlist(link_args)}

[host_machine]
system = 'genode'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
"""
    with open(out_path, "w") as f:
        f.write(content)


if __name__ == "__main__":
    main()
