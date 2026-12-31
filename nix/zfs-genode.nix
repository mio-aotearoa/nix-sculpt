# Cross-compile real upstream OpenZFS 2.4.5 userland (libzpool + libnvpair + libicp +
# libzstd + libzutil + libspl + libavl + libtpool + libunicode + libuutil) and a native
# Sculpt OS ZFS CLI (`zfs_sculpt`) 100% from source for x86_64-genode.
#
# ZERO Linux kernel, ZERO VM:
#   - Compiles OpenZFS 2.4.5's full SPA + DMU + DSL + ZAP + ARC + ZIO + LZ4 + ZSTD +
#     Fletcher4 + SHA256 + BLAKE3 + AES-GCM engine against Genode's FreeBSD 12 libc.
#   - Packages `zfs_sculpt` as a Sculpt OS depot archive (`nixsculpt/pkg/zfs/2.4.5`)
#     with persistent `/zfs` storage (`fs` `rw -> /`), `vfs_jitterentropy`, and `terminal`.
{
  pkgs,
  genodeStdenv,
  depotUser ? "nixsculpt",
}:

let
  inherit (genodeStdenv) hid;
  zfsSrc = pkgs.zfs.src;
  zfsVersion = pkgs.zfs.version;

  # Stage 1: Cross-compile real OpenZFS 2.4.5 libzpool static library suite for x86_64-genode
  libzpoolGenode = genodeStdenv.mkGenodePackage {
    pname = "openzfs-libzpool-genode";
    version = zfsVersion;
    src = zfsSrc;
    patches = [ ../patches/openzfs-genode-short-io.patch ];

    nativeBuildInputs = [ pkgs.python3 ];
    ZFS_VERSION = zfsVersion;

    buildPhase = ''
      runHook preBuild
      python3 "${../scripts/build-openzfs-genode.py}" \
        "$PWD" \
        "${./zfs/genode_zfs_compat.c}" \
        "$TMPDIR/zfs-build" \
        "$out"
      runHook postBuild
    '';

    installPhase = "true";
  };

  # Stage 2: Compile & link native Genode ELF `zfs_sculpt` against real OpenZFS 2.4.5 libzpool
  zfsBinary = genodeStdenv.mkGenodePackage {
    pname = "zfs-sculpt-bin";
    version = zfsVersion;
    dontUnpack = true;

    buildPhase = ''
      runHook preBuild

      mkdir -p "$TMPDIR/genode-libs" "$TMPDIR/build"
      genode_populate_lib_dir "$TMPDIR/genode-libs"
      POSIX_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" posix)"
      ln -sf "$POSIX_BIN/posix.lib.so" "$TMPDIR/genode-libs/posix.lib.so"

      "$GENODE_CC" $GENODE_COMMON_FLAGS $GENODE_C_INC \
        -std=gnu99 -O2 -fno-strict-aliasing -w \
        -include "${libzpoolGenode}/include/zfs_config.h" \
        -include "${zfsSrc}/include/os/freebsd/spl/sys/ccompile.h" \
        -I"${libzpoolGenode}/include" \
        -I"${zfsSrc}/lib/libspl/include" \
        -I"${zfsSrc}/lib/libspl/include/os/freebsd" \
        -I"${zfsSrc}/include" \
        -I"${zfsSrc}/module/icp/include" \
        -I"${zfsSrc}/lib/libzutil" \
        -I"${zfsSrc}/include/os/freebsd/zfs" \
        -isystem "$GENODE_ZLIB_API/include" \
        -D_GNU_SOURCE -D_REENTRANT -D_FILE_OFFSET_BITS=64 -D_LARGEFILE64_SOURCE \
        -DLIB_ZPOOL_BUILD -DDEBUG -UNDEBUG -DZFS_DEBUG \
        -c "${../examples/sculpt-zfs/zfs_sculpt.c}" \
        -o "$TMPDIR/build/zfs_sculpt.o"

      "$GENODE_CC" \
        -m64 \
        -nostdlib \
        -Wl,-Ttext=0x01000000 \
        -Wl,--gc-sections \
        -Wl,--allow-shlib-undefined \
        -Wl,--dynamic-linker=ld.lib.so \
        -Wl,--eh-frame-hdr \
        -Wl,-rpath-link="$TMPDIR/genode-libs" \
        -Wl,-T -Wl,"$GENODE_DYN_LD" \
        -Wl,--dynamic-list="$GENODE_DYN_DL" \
        "$TMPDIR/build/zfs_sculpt.o" \
        -L"$TMPDIR/genode-libs" \
        -Wl,--start-group \
          "${libzpoolGenode}/lib/libopenzfs_genode.a" \
          -l:zlib.lib.so \
          -l:libcrypto-minimal.lib.so \
          -Wl,--no-as-needed \
          -l:posix.lib.so \
          -Wl,--as-needed \
          -l:libc.lib.so \
          -l:libm.lib.so \
          -l:ld.lib.so \
          "$GENODE_LIBGCC" \
        -Wl,--end-group \
        -o "$TMPDIR/build/zfs_sculpt.unstripped"

      genode_finalize_elf \
        "$TMPDIR/build/zfs_sculpt.unstripped" \
        "$TMPDIR/build/zfs_sculpt" \
        "$TMPDIR/build/zfs_sculpt.debug"

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      cp "$TMPDIR/build/zfs_sculpt" "$out/bin/zfs_sculpt"
      cp "$TMPDIR/build/zfs_sculpt.debug" "$out/bin/zfs_sculpt.debug"
      runHook postInstall
    '';
  };

  configHid = hid.toHID {
    root = "config";
    children = [
      {
        tag = "arg";
        attrs = {
          value = "zfs_sculpt";
        };
      }
      {
        tag = "arg";
        attrs = {
          value = "self-test";
        };
      }
      {
        tag = "arg";
        attrs = {
          value = "/zfs/tank.img";
        };
      }
      {
        tag = "libc";
        attrs = {
          stdin = "/dev/terminal";
          stdout = "/dev/terminal";
          stderr = "/dev/terminal";
          pipe = "/pipe";
          rtc = "/dev/rtc";
          rng = "/dev/urandom";
        };
        children = [
          {
            tag = "pthread";
            attrs = {
              placement = "single-cpu";
            };
          }
        ];
      }
      {
        tag = "vfs";
        children = [
          {
            tag = "dir";
            name = "dev";
            children = [
              {
                tag = "device";
                children = [ { tag = "log"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "null"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "zero"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "rtc"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "terminal"; } ];
              }
              {
                tag = "device";
                name = "random";
                children = [ { tag = "jitterentropy"; } ];
              }
              {
                tag = "device";
                name = "urandom";
                children = [ { tag = "jitterentropy"; } ];
              }
            ];
          }
          {
            tag = "dir";
            name = "pipe";
            children = [ { tag = "pipe"; } ];
          }
          {
            tag = "dir";
            name = "tmp";
            children = [ { tag = "ram"; } ];
          }
          {
            tag = "dir";
            name = "zfs";
            children = [
              {
                tag = "fs";
                attrs = {
                  label = "rw -> /";
                  writeable = true;
                };
              }
            ];
          }
        ];
      }
    ];
  };

  zfsPkg = genodeStdenv.mkSculptDepotPkg {
    pname = "zfs-genode";
    version = zfsVersion;
    binaryName = "zfs_sculpt";
    inherit depotUser configHid;

    binaryDrv = zfsBinary;
    binaryPath = "bin/zfs_sculpt";
    debugPath = "bin/zfs_sculpt.debug";

    readme = "OpenZFS ${zfsVersion} (libzpool SPA/DMU/DSL/ZAP/ARC/CoW snapshots) running natively on Sculpt OS (x86_64-genode, zero Linux kernel)";
    licenseText = "CDDL-1.0 (OpenZFS)";

    runtimeSpec = {
      ram = "256M";
      caps = 1000;
      requires = [
        "file_system"
        "rtc"
        "terminal"
        "timer"
      ];
      content = [
        "libc.lib.so"
        "libcrypto-minimal.lib.so"
        "libm.lib.so"
        "posix.lib.so"
        "vfs.lib.so"
        "vfs_jitterentropy.lib.so"
        "vfs_pipe.lib.so"
        "zlib.lib.so"
        "zfs_sculpt"
        "zfs_sculpt.config"
      ];
    };

    genodeSrcArchives = [
      "libc"
      "openssl-minimal"
      "posix"
      "vfs"
      "vfs_jitterentropy"
      "vfs_pipe"
      "zlib"
    ];

    meta = with pkgs.lib; {
      description = "Upstream OpenZFS ${zfsVersion} (libzpool) cross-compiled from source for Sculpt OS (x86_64-genode, zero Linux kernel)";
      homepage = "https://openzfs.org/";
      license = licenses.cddl;
      platforms = [ "x86_64-linux" ];
    };
  };
in
zfsPkg
// {
  inherit libzpoolGenode zfsBinary;
}
