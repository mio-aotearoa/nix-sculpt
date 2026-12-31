# Live QEMU/KVM self-hosting compilation test: compile `sculpt-telegram` (Qt 6.8.3 +
# official TDLib 1.8.72) DIRECTLY ON SCULPT OS (`base-hw`, ZERO Linux kernel, ZERO VM!)
#
# Boots Genode's `base-hw` microkernel in QEMU/KVM with:
#   - Native Nix 2.35.6 (`x86_64-genode`)
#   - Native GCC 14.2.0 (`gcc_x86.tar`) + Binutils 2.44 (`binutils_x86.tar`)
#   - Native Qt 6.8.3 `moc` (`qt6-moc-genode`)
#   - `examples/sculpt-telegram/src/*` + Sculpt Qt6/TDLib/libc/stdcxx/openssl/zlib SDK
#
# Runs `/bin/nix build -L -f /src/sculpt-telegram/build.nix` directly on Sculpt OS to
# run `moc`, compile all 5 C++17 translation units, link `$out/bin/sculpt_telegram`,
# and then EXECUTES `$out/bin/sculpt_telegram --version` live on Sculpt OS!
{
  pkgs,
  mkGenodeQemuTest,
  genodeSrc,
  sculptDesktopDepot,
  nixGenode,
  qt6MocGenode,
  genodeNativeToolchain,
  tdlibGenode,
}:

let
  runTestScript = pkgs.writeText "run-sculpt-telegram-selfhost.sh" ''
    export PATH=/bin:/usr/bin
    export HOME=/nix/home
    export TMPDIR=/tmp
    export NIX_CONF_DIR=/etc/nix
    export LANG=C.UTF-8
    export LC_ALL=C.UTF-8

    echo "=== [1/3] Compiling sculpt-telegram natively via /bin/nix on Sculpt OS (base-hw) ==="
    OUT=$(/bin/nix build -L --no-link --print-out-paths -f /src/sculpt-telegram/build.nix) || {
      echo "FAIL: nix build sculpt-telegram ($?)"
      exit 1
    }
    echo "BUILT_SCULPT_TELEGRAM=$OUT"

    echo "=== [2/3] Inspecting self-compiled sculpt_telegram in /nix/store ==="
    /bin/nix path-info "$OUT" || { echo "FAIL: nix path-info"; exit 1; }
    /bin/ls -lh "$OUT/bin/sculpt_telegram"

    echo "=== [3/3] Executing freshly self-compiled sculpt_telegram --version live on Sculpt OS ==="
    /bin/cp "$OUT/bin/sculpt_telegram" /tmp/sculpt_telegram || { echo "FAIL: cp sculpt_telegram"; exit 1; }
    /tmp/sculpt_telegram --version || { echo "FAIL: sculpt_telegram --version ($?)"; exit 1; }

    echo "=== SCULPT_TELEGRAM_SELFHOST_BUILD_PASSED ==="
  '';

  genodeRunScript = pkgs.writeText "sculpt_telegram_selfhost.run" ''
    create_boot_directory

    import_from_depot [depot_user]/src/[base_src] \
                      [depot_user]/src/init \
                      [depot_user]/src/libc \
                      [depot_user]/src/posix \
                      [depot_user]/src/stdcxx \
                      [depot_user]/src/ncurses \
                      [depot_user]/src/openssl-minimal \
                      [depot_user]/src/curl-minimal \
                      [depot_user]/src/libarchive \
                      [depot_user]/src/liblzma \
                      [depot_user]/src/zlib \
                      [depot_user]/src/expat \
                      [depot_user]/src/freetype \
                      [depot_user]/src/jpeg \
                      [depot_user]/src/libpng \
                      [depot_user]/src/libdrm \
                      [depot_user]/src/mesa-minimal \
                      [depot_user]/src/qt6_base \
                      [depot_user]/src/qt6_component \
                      [depot_user]/src/vfs \
                      [depot_user]/src/vfs_gpu \
                      [depot_user]/src/vfs_pipe \
                      [depot_user]/src/vfs_jitterentropy \
                      [depot_user]/src/cached_fs_rom \
                      [depot_user]/src/bash-minimal \
                      [depot_user]/src/coreutils-minimal

    install_config {
    config | verbose: yes

    + parent-provides
      + service ROM
      + service LOG
      + service RM
      + service CPU
      + service PD
      + service IRQ
      + service IO_PORT
      + service IO_MEM

    + default-route
      + any-service
        + parent
        + any-child

    + default | caps: 100 | ram: 2M

    + start timer | caps: 100 | ram: 2M
      + provides | + service Timer

    + start vfs | caps: 8000 | ram: 2048M
      + provides | + service File_system
      + config
      | + vfs
      | | + tar bash-minimal.tar
      | | + tar coreutils-minimal.tar
      | | + tar binutils_x86.tar
      | | + tar gcc_x86.tar
      | | + tar tools-genode.tar
      | | + tar telegram-sdk.tar
      | | + dir dev
      | |   + device | + log
      | |   + device | + null
      | |   + device | + zero
      | |   + device random  | + jitterentropy
      | |   + device urandom | + jitterentropy
      | |   + inline rtc | : 2026-12-31 00:00
      | | + dir pipe | + pipe
      | | + dir tmp  | + ram
      | | + dir etc
      | |   + dir nix
      | |     + inline nix.conf
      | |       : experimental-features = nix-command flakes
      | |       : sandbox = false
      | |       : build-users-group =
      | |       : use-sqlite-wal = false
      | |       : compress-build-log = false
      | |       : substituters =
      | | + dir nix  | + ram
      | + policy | label_prefix: vfs_rom | root: /
      | + default-policy | root: / | writeable: yes
      + route
        + any-service
          + parent
          + any-child

    + start vfs_rom | caps: 2000 | ram: 512M
      + binary cached_fs_rom
      + provides | + service ROM
      + config
      + route
        + service File_system | + child vfs
        + any-service         | + parent

    + start /bin/bash | caps: 36000 | ram: 3072M
      + exit | propagate: yes
      + config
      | + libc
      |   stdin: /dev/null | stdout: /dev/log | stderr: /dev/log
      |   rtc:   /dev/rtc  | pipe:   /pipe    | rng: /dev/urandom
      |   fork_ram: 128M   | fork_caps: 600
      | | + stack   | size: 960K
      | | + pthread | placement: single-cpu
      | + vfs | + fs
      | + arg | value: bash
      | + arg | value: /src/sculpt-telegram/run-test.sh
      | + env PATH  | : /bin:/usr/bin
      | + env HOME  | : /nix/home
      | + env SHELL | : /bin/bash
      + route
        + service File_system                     | + child vfs
        + service ROM | label_suffix: .lib.so     | + parent
        + service ROM | label_last:   /bin/bash   | + child vfs_rom
        + service ROM | label_prefix: /bin            | + child vfs_rom
        + service ROM | label_prefix: /usr            | + child vfs_rom
        + service ROM | label_prefix: /libexec        | + child vfs_rom
        + service ROM | label_prefix: /x86_64-pc-elf  | + child vfs_rom
        + service ROM | label_prefix: /tmp            | + child vfs_rom
        + service ROM | label_prefix: /nix/store      | + child vfs_rom
        + any-service
          + parent
          + any-child
    -
    }

    build_boot_image { binutils_x86.tar gcc_x86.tar tools-genode.tar telegram-sdk.tar }
  '';
in
mkGenodeQemuTest {
  name = "sculpt-telegram-selfhost-test";
  runName = "sculpt_telegram_selfhost";
  runScript = genodeRunScript;
  passMarker = "SCULPT_TELEGRAM_SELFHOST_BUILD_PASSED";
  banner = "Booting Sculpt OS (base-hw) + native GCC 14.2 + Qt6 moc + Nix 2.35 to compile sculpt-telegram ON Sculpt OS...";
  ramMB = 7168;
  smp = 4;
  timeoutSeconds = 420;
  prepareBinPhase = ''
    # 1. Native binutils_x86.tar and gcc_x86.tar
    cp "${genodeNativeToolchain}/tar/binutils_x86.tar" "$WORK_GENODE/build/x86_64/bin/binutils_x86.tar"
    cp "${genodeNativeToolchain}/tar/gcc_x86.tar" "$WORK_GENODE/build/x86_64/bin/gcc_x86.tar"

    # 2. Native /bin/nix + /bin/moc + /bin/sh
    mkdir -p "$TMPDIR/tools-tar/bin"
    cp "${nixGenode}/bin/nix" "$TMPDIR/tools-tar/bin/nix"
    cp "${qt6MocGenode}/bin/moc" "$TMPDIR/tools-tar/bin/moc"
    chmod 0755 "$TMPDIR/tools-tar/bin/nix" "$TMPDIR/tools-tar/bin/moc"
    ln -s bash "$TMPDIR/tools-tar/bin/sh"
    tar -cf "$WORK_GENODE/build/x86_64/bin/tools-genode.tar" -C "$TMPDIR/tools-tar" .

    # 3. sculpt-telegram sources + Sculpt OS C++/Qt6/TDLib SDK
    DEPOT="${sculptDesktopDepot}/depot/genodelabs"
    depot_dir() { find "$DEPOT/$1/$2" -mindepth 1 -maxdepth 1 -type d | head -n1; }

    mkdir -p \
      "$TMPDIR/sdk-tar/src/sculpt-telegram" \
      "$TMPDIR/sdk-tar/sdk/qt6" \
      "$TMPDIR/sdk-tar/sdk/tdlib" \
      "$TMPDIR/sdk-tar/sdk/libc" \
      "$TMPDIR/sdk-tar/sdk/stdcxx" \
      "$TMPDIR/sdk-tar/sdk/openssl" \
      "$TMPDIR/sdk-tar/sdk/zlib" \
      "$TMPDIR/sdk-tar/sdk/ld" \
      "$TMPDIR/sdk-tar/sdk/libs"

    cp -r "${../examples/sculpt-telegram/src}" "$TMPDIR/sdk-tar/src/sculpt-telegram/src"
    cp "${../scripts/sculpt-telegram-selfhost.nix}" "$TMPDIR/sdk-tar/src/sculpt-telegram/build.nix"
    cp "${runTestScript}" "$TMPDIR/sdk-tar/src/sculpt-telegram/run-test.sh"
    chmod -R u+w "$TMPDIR/sdk-tar/src"
    chmod 0755 "$TMPDIR/sdk-tar/src/sculpt-telegram/run-test.sh"

    cp -r "$(depot_dir api qt6_base)/include" "$TMPDIR/sdk-tar/sdk/qt6/"
    cp -r "$(depot_dir api qt6_base)/mkspecs" "$TMPDIR/sdk-tar/sdk/qt6/"
    cp -r "${tdlibGenode}/include" "$TMPDIR/sdk-tar/sdk/tdlib/"
    cp -r "${tdlibGenode}/lib" "$TMPDIR/sdk-tar/sdk/tdlib/"
    cp -r "$(depot_dir api libc)/include" "$TMPDIR/sdk-tar/sdk/libc/"
    cp -r "$(depot_dir api stdcxx)/include" "$TMPDIR/sdk-tar/sdk/stdcxx/"
    cp -r "$(depot_dir api openssl-minimal)/include" "$TMPDIR/sdk-tar/sdk/openssl/"
    cp -r "$(depot_dir api zlib)/include" "$TMPDIR/sdk-tar/sdk/zlib/"
    cp "${genodeSrc}/repos/base/src/ld/genode_dyn.ld" "$TMPDIR/sdk-tar/sdk/ld/"
    cp "${genodeSrc}/repos/base/src/ld/genode_dyn.dl" "$TMPDIR/sdk-tar/sdk/ld/"

    for f in \
      "$(depot_dir bin/x86_64 base-hw-pc)/ld.lib.so" \
      "$(depot_dir bin/x86_64 libc)/libc.lib.so" \
      "$(depot_dir bin/x86_64 libc)/libm.lib.so" \
      "$(depot_dir bin/x86_64 stdcxx)/stdcxx.lib.so" \
      "$(depot_dir bin/x86_64 openssl-minimal)/libssl-minimal.lib.so" \
      "$(depot_dir bin/x86_64 openssl-minimal)/libcrypto-minimal.lib.so" \
      "$(depot_dir bin/x86_64 zlib)/zlib.lib.so" \
      "$(depot_dir bin/x86_64 mesa-minimal)/mesa-minimal.lib.so" \
      "$(depot_dir bin/x86_64 qt6_component)/qt6_component.lib.so" \
      "$(depot_dir bin/x86_64 qt6_base)/libQt6Core.lib.so" \
      "$(depot_dir bin/x86_64 qt6_base)/libQt6Gui.lib.so" \
      "$(depot_dir bin/x86_64 qt6_base)/libQt6Widgets.lib.so"
    do
      cp "$f" "$TMPDIR/sdk-tar/sdk/libs/"
    done

    tar -cf "$WORK_GENODE/build/x86_64/bin/telegram-sdk.tar" -C "$TMPDIR/sdk-tar" .
  '';
}
