#!/usr/bin/env python3
"""Cross-compile real upstream OpenZFS 2.4.5 userland (libzpool + libnvpair + libicp +
libzstd + libzutil + libspl + libavl + libtpool + libunicode + libuutil) for Sculpt OS
(x86_64-genode, zero Linux kernel)."""

import concurrent.futures
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path


def parse_makefile_sources(makefile_path: Path, var_names: list[str], rel_dir: str) -> list[str]:
    text = makefile_path.read_text()
    # Join backslash-continued lines
    text = re.sub(r"\\\n", " ", text)
    sources = []
    for var in var_names:
        for m in re.finditer(rf"^{re.escape(var)}\s*\+?=\s*(.*)$", text, re.MULTILINE):
            for tok in m.group(1).split():
                if tok.startswith("$("):
                    continue
                tok = tok.replace("%D%", rel_dir)
                if tok.endswith(".c"):
                    sources.append(tok)
    return sources


def write_zfs_config(build_dir: Path, zfs_version: str) -> None:
    (build_dir / "zfs_config.h").write_text(f"""#ifndef ZFS_CONFIG_H
#define ZFS_CONFIG_H

#define ZFS_META_NAME "zfs"
#define ZFS_META_VERSION "{zfs_version}"
#define ZFS_META_RELEASE "1"
#define ZFS_META_LICENSE "CDDL"
#define ZFS_META_ALIAS "zfs-{zfs_version}-1"
#define ZFS_META_AUTHOR "OpenZFS"
#define PACKAGE "zfs"
#define PACKAGE_NAME "zfs"
#define PACKAGE_VERSION "{zfs_version}"
#define PACKAGE_STRING "zfs {zfs_version}"
#define VERSION "{zfs_version}"

#define _GNU_SOURCE 1
#define _REENTRANT 1
#define _FILE_OFFSET_BITS 64
#define _LARGEFILE64_SOURCE 1
#define __GENODE_ZFS__ 1

#define HAVE_ZLIB 1
#define HAVE_CLOCK_GETTIME 1
#define HAVE_DLFCN_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_STDINT_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRINGS_H 1
#define HAVE_STRING_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_UNISTD_H 1
#define HAVE_STRLCPY 1
#define HAVE_STRLCAT 1
#define HAVE_STRERROR_R 1
#define HAVE_STRSIGNAL 1
#define HAVE_ISSETUGID 1
#define HAVE_PTHREAD_MUTEX_RECURSIVE 1
#define HAVE_LIBCRYPTO 1

#define LIBEXECDIR "/libexec"
#define ZFSEXECDIR "/libexec/zfs"
#define RUNSTATEDIR "/tmp"
#define SBINDIR "/bin"
#define SYSCONFDIR "/etc"
#define PKGDATADIR "/share/zfs"
#define TEXT_DOMAIN "zfs-genode-user"

#define SPL_META_VERSION ZFS_META_VERSION
#define SPL_META_RELEASE ZFS_META_RELEASE

#ifndef __ASSEMBLER__
#include <pthread.h>
#include <stddef.h>
int pthread_getname_np(pthread_t thread, char *name, size_t len);
int pthread_setname_np(pthread_t thread, const char *name);
#endif

#endif
""")

    inc_dir = build_dir / "include"
    (inc_dir / "rpc").mkdir(parents=True, exist_ok=True)
    (inc_dir / "zfs_gitrev.h").write_text(f'#define ZFS_META_GITREV "zfs-{zfs_version}-genode"\n')

    # Minimal <rpc/types.h> companion for Genode libc's <rpc/xdr.h>
    (inc_dir / "rpc/types.h").write_text("""#ifndef _GENODE_RPC_TYPES_H
#define _GENODE_RPC_TYPES_H
#include <sys/types.h>
#include <stdint.h>
#include <stdlib.h>
typedef int bool_t;
typedef int enum_t;
#ifndef FALSE
#define FALSE (0)
#endif
#ifndef TRUE
#define TRUE (1)
#endif
#ifndef __dontcare__
#define __dontcare__ -1
#endif
#ifndef mem_alloc
#define mem_alloc(bsize) malloc(bsize)
#endif
#ifndef mem_free
#define mem_free(ptr, bsize) free(ptr)
#endif
#endif
""")

    # Minimal <libintl.h> no-op shim for Genode libc (no GNU gettext)
    (inc_dir / "libintl.h").write_text("""#ifndef _GENODE_LIBINTL_H
#define _GENODE_LIBINTL_H
#define gettext(s) (s)
#define dgettext(d, s) (s)
#define dcgettext(d, s, c) (s)
#define ngettext(s1, s2, n) ((n) == 1 ? (s1) : (s2))
#define dngettext(d, s1, s2, n) ((n) == 1 ? (s1) : (s2))
#define textdomain(d) ((char *)(d))
#define bindtextdomain(d, p) ((char *)(p))
#endif
""")


def main():
    if len(sys.argv) != 5:
        sys.exit(f"Usage: {sys.argv[0]} <zfs-src-dir> <compat-c> <build-dir> <out-dir>")

    src_dir = Path(sys.argv[1]).resolve()
    compat_c = Path(sys.argv[2]).resolve()
    build_dir = Path(sys.argv[3]).resolve()
    out_dir = Path(sys.argv[4]).resolve()
    build_dir.mkdir(parents=True, exist_ok=True)
    obj_dir = build_dir / "objs"
    obj_dir.mkdir(parents=True, exist_ok=True)

    zfs_version = os.environ.get("ZFS_VERSION", "2.4.5")
    write_zfs_config(build_dir, zfs_version)

    cc = os.environ["GENODE_CC"]
    ar = os.environ["GENODE_AR"]
    common_flags = shlex.split(os.environ["GENODE_COMMON_FLAGS"])
    c_inc = shlex.split(os.environ["GENODE_C_INC"])
    zlib_inc = f"{os.environ['GENODE_ZLIB_API']}/include"
    openssl_inc = f"{os.environ['GENODE_OPENSSL_API']}/include"
    jobs = int(os.environ.get("NIX_BUILD_CORES", "8"))

    base_includes = [
        "-include", str(build_dir / "zfs_config.h"),
        "-include", str(src_dir / "include/os/freebsd/spl/sys/ccompile.h"),
        f"-I{build_dir}/include",
        f"-I{src_dir}/lib/libspl/include",
        f"-I{src_dir}/lib/libspl/include/os/freebsd",
        f"-I{src_dir}/include",
        f"-I{src_dir}/module/icp/include",
        f"-I{src_dir}/lib/libzutil",
        f"-I{src_dir}/include/os/freebsd/zfs",
        "-isystem", zlib_inc,
        "-isystem", openssl_inc,
        "-isystem", f"{openssl_inc}/spec/64bit",
    ]

    base_cflags = (
        common_flags
        + c_inc
        + base_includes
        + [
            "-std=gnu99",
            "-O2",
            "-fno-strict-aliasing",
            "-Wno-error",
            "-w",
            "-D_GNU_SOURCE",
            "-D_REENTRANT",
            "-D_FILE_OFFSET_BITS=64",
            "-D_LARGEFILE64_SOURCE",
            "-DLIB_ZPOOL_BUILD",
            "-DDEBUG",
            "-UNDEBUG",
            "-DZFS_DEBUG",
        ]
    )

    # Collect sources directly from upstream OpenZFS 2.4.5 Makefile.am definitions
    sources: list[tuple[Path, list[str]]] = []

    # 1. libspl (portable core — Genode platform shims supplied by genode_zfs_compat.c)
    spl_core = [
        "lib/libspl/assert.c",
        "lib/libspl/backtrace.c",
        "lib/libspl/atomic.c",
        "lib/libspl/getexecname.c",
        "lib/libspl/list.c",
        "lib/libspl/mkdirp.c",
        "lib/libspl/page.c",
        "lib/libspl/strlcat.c",
        "lib/libspl/strlcpy.c",
        "lib/libspl/timestamp.c",
        "lib/libspl/tunables.c",
    ]
    for s in spl_core:
        p = src_dir / s
        if p.exists():
            sources.append((p, []))

    # 2. libavl, libunicode, libtpool, libuutil, libnvpair
    for rel_dir, vars_list in [
        ("lib/libavl", ["nodist_libavl_la_SOURCES"]),
        ("lib/libunicode", ["nodist_libunicode_la_SOURCES"]),
        ("lib/libtpool", ["libtpool_la_SOURCES"]),
        ("lib/libuutil", ["libuutil_la_SOURCES"]),
        ("lib/libnvpair", ["dist_libnvpair_la_SOURCES", "nodist_libnvpair_la_SOURCES"]),
    ]:
        for s in parse_makefile_sources(src_dir / rel_dir / "Makefile.am", vars_list, rel_dir):
            sources.append((src_dir / s, []))

    # 3. libzutil (upstream portable core including zutil_import.c for zpool_read_label)
    for s in [
        "lib/libzutil/zutil_device_path.c",
        "lib/libzutil/zutil_import.c",
        "lib/libzutil/zutil_nicenum.c",
        "lib/libzutil/zutil_pool.c",
    ]:
        sources.append((src_dir / s, []))

    # 4. libicp (portable C + baseline x86_64 AES/SHA2 implementations; no AVX/AES-NI required)
    icp_srcs = parse_makefile_sources(
        src_dir / "lib/libicp/Makefile.am", ["nodist_libicp_la_SOURCES"], "lib/libicp"
    )
    for s in icp_srcs:
        if "asm-" in s or "aes_impl_aesni" in s or "gcm_pclmulqdq" in s:
            continue
        sources.append((src_dir / s, []))
    for baseline_x64 in [
        "module/icp/asm-x86_64/aes/aeskey.c",
        "module/icp/asm-x86_64/aes/aes_amd64.S",
        "module/icp/asm-x86_64/sha2/sha256-x86_64.S",
        "module/icp/asm-x86_64/sha2/sha512-x86_64.S",
    ]:
        sources.append((src_dir / baseline_x64, []))

    # 5. libzstd (needs zstd_compat_wrapper.h; avoid shadowing libc <stdlib.h> in zfs_zstd.c)
    zstd_srcs = parse_makefile_sources(
        src_dir / "lib/libzstd/Makefile.am", ["nodist_libzstd_la_SOURCES"], "lib/libzstd"
    )
    zstd_lib_extra = [
        "-include", str(src_dir / "module/zstd/include/zstd_compat_wrapper.h"),
        f"-I{src_dir}/module/zstd/include",
        "-fno-tree-vectorize",
    ]
    zstd_glue_extra = [
        "-include", str(src_dir / "module/zstd/include/zstd_compat_wrapper.h"),
        "-fno-tree-vectorize",
    ]
    for s in zstd_srcs:
        extra = zstd_glue_extra if s.endswith("zfs_zstd.c") else zstd_lib_extra
        sources.append((src_dir / s, extra))

    # 6. libzpool (the full OpenZFS 2.4.5 SPA + DMU + DSL + ZAP + ARC + ZIO engine!)
    zpool_srcs = parse_makefile_sources(
        src_dir / "lib/libzpool/Makefile.am",
        ["dist_libzpool_la_SOURCES", "nodist_libzpool_la_SOURCES", "ZCP_SOURCES"],
        "lib/libzpool",
    )
    skip_simd = (
        "aarch64_neon",
        "avx2",
        "avx512",
        "powerpc_altivec",
        "fletcher_intel",
        "fletcher_sse",
        "raidz_math_sse2",
        "raidz_math_ssse3",
    )
    for s in zpool_srcs:
        if any(k in s for k in skip_simd):
            continue
        sources.append((src_dir / s, [f"-I{src_dir}/module/lua/include"]))

    # 7. Genode compatibility layer (standalone new file, zero duplicated upstream code)
    sources.append((compat_c, []))

    # Deduplicate preserving order
    seen = set()
    unique_sources = []
    for p, extra in sources:
        if p not in seen:
            seen.add(p)
            unique_sources.append((p, extra))

    print(f"Compiling {len(unique_sources)} OpenZFS 2.4.5 C translation units for x86_64-genode ({jobs} jobs)...", flush=True)

    def compile_one(idx_item):
        idx, (src_path, extra) = idx_item
        obj_path = obj_dir / f"{idx:04d}_{src_path.stem}.o"
        if src_path.suffix == ".S":
            flags = []
            skip_next = False
            for f in base_cflags:
                if skip_next:
                    skip_next = False
                    continue
                if f == "-include":
                    skip_next = True
                    continue
                if f == "-std=gnu99":
                    continue
                flags.append(f)
            flags += ["-include", str(build_dir / "zfs_config.h"), "-D__ASSEMBLER__"]
        else:
            flags = base_cflags
        cmd = [cc] + flags + extra + ["-c", str(src_path), "-o", str(obj_path)]
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            return (src_path, res.stderr)
        return (obj_path, None)

    objs = []
    errors = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=jobs) as ex:
        for res_path, err in ex.map(compile_one, enumerate(unique_sources)):
            if err is not None:
                errors.append((res_path, err))
            else:
                objs.append(res_path)

    if errors:
        print(f"FAILED: {len(errors)}/{len(unique_sources)} files had compile errors:", file=sys.stderr)
        for p, err in errors[:15]:
            print(f"--- {p} ---\n{err[:1500]}", file=sys.stderr)
        sys.exit(1)

    (out_dir / "lib").mkdir(parents=True, exist_ok=True)
    (out_dir / "include").mkdir(parents=True, exist_ok=True)

    lib_path = out_dir / "lib/libopenzfs_genode.a"
    subprocess.run([ar, "rcs", str(lib_path)] + [str(o) for o in objs], check=True)
    subprocess.run(["cp", "-r", str(build_dir / "include") + "/.", str(out_dir / "include/")], check=True)
    subprocess.run(["cp", str(build_dir / "zfs_config.h"), str(out_dir / "include/")], check=True)

    print(f"OK: built {lib_path} ({lib_path.stat().st_size // 1024} KiB, {len(objs)} objects)", flush=True)


if __name__ == "__main__":
    main()
