# Cross-compile real upstream Nix 2.35.6+1 100% from source for Sculpt OS (Genode x86_64)
#
# ZERO Linux kernel, ZERO VM:
#   - Compiles Nix 2.35 (`libutil`, `libstore`, `libfetchers`, `libexpr`, `libflake`,
#     `libmain`, `libcmd`, and `nix` CLI) natively with `genode-x86-g++` (C++23)
#   - System triple: `x86_64-genode`
#   - Links natively against Genode's `ld.lib.so`, `libc.lib.so`, `libm.lib.so`,
#     `stdcxx.lib.so`, `openssl-minimal`, `curl-minimal`, `libarchive`, `zlib`, `liblzma`,
#     plus our cross-compiled static `nix-genode-sysroot` (`boost`, `sqlite3`, `libgit2`,
#     `libblake3`, `brotli`, `zstd`, `libsodium`, `editline`, `bzip2`).
#   - Packages `nix` as a Sculpt OS depot package (`nixsculpt/pkg/nix/2.35.6`) with
#     `vfs_lxip` (DHCP TCP/IP), `vfs_pipe`, `vfs_jitterentropy`, persistent `/nix` store,
#     and interactive `terminal` session.
{
  pkgs,
  genodeStdenv,
  nixGenodeDeps,
  depotUser ? "nixsculpt",
}:

let
  inherit (genodeStdenv) hid;
  nixSrc = pkgs.nixVersions.nixComponents_2_35.nix-util.src;
  nixVersion = "2.35.6";

  # Stage 1: Cross-compile upstream Nix 2.35 with Meson for Genode x86_64
  nixBinary = genodeStdenv.mkGenodePackage {
    pname = "nix-genode-bin";
    version = nixVersion;
    src = nixSrc;
    patches = [ ../patches/nix-2.35-genode.patch ];

    postPatch = ''
      cp "${./nix/genode-posix-compat.cc}" src/nix/genode-posix-compat.cc
    '';

    nativeBuildInputs = with pkgs; [
      bison
      flex
      jq
      meson
      ninja
      pkg-config
      python3
    ];

    buildPhase = ''
      runHook preBuild

      # 1. Populate Genode shared library link dir (adding posix, curl-minimal, libarchive, liblzma)
      mkdir -p "$TMPDIR/genode-libs"
      genode_populate_lib_dir "$TMPDIR/genode-libs"
      POSIX_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" posix)"
      CURL_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" curl-minimal)"
      LIBARCHIVE_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" libarchive)"
      LZMA_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" liblzma)"
      ln -sf "$POSIX_BIN/posix.lib.so" "$TMPDIR/genode-libs/posix.lib.so"
      ln -sf "$CURL_BIN/curl-minimal.lib.so" "$TMPDIR/genode-libs/curl-minimal.lib.so"
      ln -sf "$LIBARCHIVE_BIN/libarchive.lib.so" "$TMPDIR/genode-libs/libarchive.lib.so"
      ln -sf "$LZMA_BIN/liblzma.lib.so" "$TMPDIR/genode-libs/liblzma.lib.so"

      # Ensure Boost is found from our cross-compiled sysroot
      export BOOST_ROOT="${nixGenodeDeps}"
      export BOOST_INCLUDEDIR="${nixGenodeDeps}/include"
      export BOOST_LIBRARYDIR="${nixGenodeDeps}/lib"
      export PKG_CONFIG_LIBDIR="${nixGenodeDeps}/lib/pkgconfig"
      export PKG_CONFIG_PATH="${nixGenodeDeps}/lib/pkgconfig"

      # Generate Meson cross-file targeting Genode x86_64
      python3 "${../scripts/gen-meson-cross.py}" \
        "$TMPDIR/genode-cross.ini" \
        "$TMPDIR/genode-libs" \
        "${nixGenodeDeps}" \
        "${pkgs.bash}/bin/bash"

      meson setup build-genode \
        --cross-file "$TMPDIR/genode-cross.ini" \
        --prefix "$out" \
        --buildtype release \
        -Ddefault_library=static \
        -Ddoc-gen=false \
        -Dunit-tests=false \
        -Dfunctional-tests=false \
        -Djson-schema-checks=false \
        -Dlibutil:cpuid=disabled \
        -Dlibstore:seccomp-sandboxing=disabled \
        -Dlibstore:s3-aws-auth=disabled \
        -Dlibstore:embedded-sandbox-shell=false \
        -Dlibstore:sandbox-shell=/bin/sh \
        -Dlibexpr:gc=disabled \
        -Dlibcmd:markdown=disabled \
        -Dnix:mimalloc=disabled \
        -Dnix:plugin-c-api=false

      ninja -C build-genode -j"$NIX_BUILD_CORES" src/nix/nix

      genode_finalize_elf \
        build-genode/src/nix/nix \
        build-genode/nix.stripped \
        build-genode/nix.debug

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      cp build-genode/nix.stripped "$out/bin/nix"
      cp build-genode/nix.debug "$out/bin/nix.debug"
      for cmd in nix-build nix-channel nix-collect-garbage nix-copy-closure nix-daemon nix-env nix-hash nix-instantiate nix-prefetch-url nix-shell nix-store; do
        ln -s nix "$out/bin/$cmd"
      done
      runHook postInstall
    '';
  };

  # Declarative Sculpt OS VFS + libc config for native `nix` CLI
  configHid = hid.toHID {
    root = "config";
    children = [
      {
        tag = "arg";
        attrs = {
          value = "nix";
        };
      }
      {
        tag = "arg";
        attrs = {
          value = "--extra-experimental-features";
        };
      }
      {
        tag = "arg";
        attrs = {
          value = "nix-command flakes";
        };
      }
      {
        tag = "arg";
        attrs = {
          value = "repl";
        };
      }
      {
        tag = "env";
        attrs = {
          key = "HOME";
          value = "/nix/home";
        };
      }
      {
        tag = "env";
        attrs = {
          key = "TMPDIR";
          value = "/tmp";
        };
      }
      {
        tag = "env";
        attrs = {
          key = "NIX_CONF_DIR";
          value = "/etc/nix";
        };
      }
      {
        tag = "env";
        attrs = {
          key = "NIX_USER_CONF_FILES";
          value = "/nix/etc/nix.conf";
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
          socket = "/socket";
          fork_ram = "64M";
          fork_caps = 400;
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
            name = "socket";
            children = [
              {
                tag = "lxip";
                attrs = {
                  dhcp = true;
                };
              }
            ];
          }
          {
            tag = "dir";
            name = "etc";
            children = [
              {
                tag = "dir";
                name = "nix";
                children = [
                  {
                    tag = "inline";
                    name = "nix.conf";
                    raw = ''
                      : experimental-features = nix-command flakes
                      : sandbox = false
                      : build-users-group =
                      : use-sqlite-wal = false
                      : compress-build-log = false
                    '';
                  }
                ];
              }
            ];
          }
          {
            tag = "dir";
            name = "nix";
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
in
genodeStdenv.mkSculptDepotPkg {
  pname = "nix-genode";
  version = nixVersion;
  binaryName = "nix";
  inherit depotUser configHid;

  binaryDrv = nixBinary;
  binaryPath = "bin/nix";
  debugPath = "bin/nix.debug";

  readme = "Upstream Nix ${nixVersion} package manager running natively on Sculpt OS (x86_64-genode, zero Linux kernel)";
  licenseText = "GNU Lesser General Public License v2.1 or later (Nix)";

  runtimeSpec = {
    ram = "512M";
    caps = 1000;
    requires = [
      "file_system"
      "nic"
      "rtc"
      "terminal"
      "timer"
    ];
    content = [
      "curl-minimal.lib.so"
      "libarchive.lib.so"
      "libc.lib.so"
      "libcrypto-minimal.lib.so"
      "liblzma.lib.so"
      "libm.lib.so"
      "libssl-minimal.lib.so"
      "lxip.lib.so"
      "posix.lib.so"
      "stdcxx.lib.so"
      "vfs.lib.so"
      "vfs_jitterentropy.lib.so"
      "vfs_lxip.lib.so"
      "vfs_pipe.lib.so"
      "zlib.lib.so"
      "nix"
      "nix.config"
    ];
  };

  genodeSrcArchives = [
    "curl-minimal"
    "libarchive"
    "libc"
    "liblzma"
    "openssl-minimal"
    "posix"
    "stdcxx"
    "vfs"
    "vfs_jitterentropy"
    "vfs_lxip"
    "vfs_pipe"
    "zlib"
  ];

  meta = with pkgs.lib; {
    description = "Upstream Nix ${nixVersion} cross-compiled from source for Sculpt OS (x86_64-genode, zero Linux kernel)";
    homepage = "https://nixos.org/";
    license = licenses.lgpl21Plus;
    platforms = [ "x86_64-linux" ];
  };
}
