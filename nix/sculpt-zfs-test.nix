# Live QEMU/KVM test for native OpenZFS 2.4.5 (`libzpool` + `zfs_sculpt`) on Sculpt OS (base-hw)
#
# Boots Genode's base-hw microkernel in QEMU/KVM (ZERO Linux kernel, ZERO VM) and runs
# `/bin/zfs_sculpt self-test /tmp/tank.img` natively:
#   1. Creates a real 64 MiB OpenZFS 2.4.5 pool `tank` (vdev labels, Uberblocks, MOS)
#   2. Creates ZFS dataset `tank/sculpt`
#   3. Writes files via DMU objects + ZAP directory with Fletcher4 checksums & CoW TXGs
#   4. Takes a Copy-on-Write snapshot `tank/sculpt@snap1`
#   5. Mutates live data and exports the pool
#   6. Re-imports `tank` from disk and verifies snapshot immutability vs live data
{
  pkgs,
  genodeSrc,
  genodeToolchain,
  genodeContrib,
  sculptDesktopDepot,
  zfsGenode,
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };

  genodeRunScript = pkgs.writeText "sculpt_zfs_test.run" ''
    create_boot_directory

    import_from_depot [depot_user]/src/[base_src] \
                      [depot_user]/src/init \
                      [depot_user]/src/libc \
                      [depot_user]/src/posix \
                      [depot_user]/src/openssl-minimal \
                      [depot_user]/src/zlib \
                      [depot_user]/src/vfs \
                      [depot_user]/src/vfs_pipe \
                      [depot_user]/src/vfs_jitterentropy \
                      [depot_user]/src/cached_fs_rom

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

    + start vfs | caps: 1000 | ram: 256M
      + provides | + service File_system
      + config
      | + vfs
      | | + tar zfs-sculpt.tar
      | | + dir dev
      | |   + device | + log
      | |   + device | + null
      | |   + device | + zero
      | |   + device random  | + jitterentropy
      | |   + device urandom | + jitterentropy
      | |   + inline rtc | : 2026-12-31 00:00
      | | + dir pipe | + pipe
      | | + dir tmp  | + ram
      | + policy | label_prefix: vfs_rom | root: /
      | + default-policy | root: / | writeable: yes
      + route
        + any-service
          + parent
          + any-child

    + start vfs_rom | caps: 400 | ram: 64M
      + binary cached_fs_rom
      + provides | + service ROM
      + config
      + route
        + service File_system | + child vfs
        + any-service         | + parent

    + start /bin/zfs_sculpt | caps: 2000 | ram: 512M
      + exit | propagate: yes
      + config
      | + libc
      |   stdin: /dev/null | stdout: /dev/log | stderr: /dev/log
      |   rtc:   /dev/rtc  | pipe:   /pipe    | rng: /dev/urandom
      | | + pthread | placement: single-cpu
      | + vfs | + fs
      | + arg | value: zfs_sculpt
      | + arg | value: self-test
      | + arg | value: /tmp/tank.img
      + route
        + service File_system                      | + child vfs
        + service ROM | label_suffix: .lib.so      | + parent
        + service ROM | label_last: /bin/zfs_sculpt | + child vfs_rom
        + any-service
          + parent
          + any-child
    -
    }

    build_boot_image { zfs-sculpt.tar }
  '';

  image = pkgs.stdenv.mkDerivation {
    pname = "sculpt-zfs-test-image";
    version = "26.10.1";
    src = genodeSrc;

    nativeBuildInputs = hostTools.sculptBuildInputs ++ [
      genodeToolchain
    ];

    hardeningDisable = [ "all" ];
    dontConfigure = true;
    dontFixup = true;
    LANG = "C.UTF-8";
    LC_ALL = "C.UTF-8";

    buildPhase = ''
      runHook preBuild

      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"

      export WORK_GENODE="$TMPDIR/genode"
      cp -r . "$WORK_GENODE"
      chmod -R u+w "$WORK_GENODE"

      cp -r "${sculptDesktopDepot}/recipe-hashes/repos/." "$WORK_GENODE/repos/"
      rm -rf "$WORK_GENODE/contrib" "$WORK_GENODE/depot"
      mkdir -p "$WORK_GENODE/contrib" "$WORK_GENODE/depot"
      cp -a --reflink=auto "${genodeContrib}"/grub2-* "$WORK_GENODE/contrib/"
      chmod -R u+w "$WORK_GENODE/contrib"
      cp -a --reflink=auto "${sculptDesktopDepot}/depot/." "$WORK_GENODE/depot/"
      chmod -R u+w "$WORK_GENODE/depot"

      patchShebangs "$WORK_GENODE/tool"
      cp "${genodeRunScript}" "$WORK_GENODE/repos/gems/run/sculpt_zfs_test.run"

      export CROSS_DEV_PREFIX="${genodeToolchain}/bin/genode-x86-"
      export DEPOT_DIR="$WORK_GENODE/depot"

      make -f "$WORK_GENODE/tool/create_builddir" x86_64
      printf 'CROSS_DEV_PREFIX = %s\n' "$CROSS_DEV_PREFIX" > "$WORK_GENODE/build/x86_64/etc/tools.conf"

      printf '%s\n' \
        "GENODE_DIR := $WORK_GENODE" \
        'BASE_DIR   := $(GENODE_DIR)/repos/base' \
        "CONTRIB_DIR := $WORK_GENODE/contrib" \
        "MAKE += -j$NIX_BUILD_CORES" \
        "SPECS += x86_64" \
        'REPOSITORIES += $(GENODE_DIR)/repos/base-hw' \
        'REPOSITORIES += $(GENODE_DIR)/repos/base' \
        'REPOSITORIES += $(GENODE_DIR)/repos/os' \
        'REPOSITORIES += $(GENODE_DIR)/repos/gems' \
        'REPOSITORIES += $(GENODE_DIR)/repos/libports' \
        'REPOSITORIES += $(GENODE_DIR)/repos/ports' \
        'REPOSITORIES += $(GENODE_DIR)/repos/pc' \
        "RUN_OPT = --include boot_dir/hw --include image/disk" \
        > "$WORK_GENODE/build/x86_64/etc/build.conf"

      mkdir -p "$TMPDIR/zfs-tar/bin" "$WORK_GENODE/build/x86_64/bin"
      cp "${zfsGenode}/bin/zfs_sculpt" "$TMPDIR/zfs-tar/bin/zfs_sculpt"
      chmod 0755 "$TMPDIR/zfs-tar/bin/zfs_sculpt"
      tar -cf "$WORK_GENODE/build/x86_64/bin/zfs-sculpt.tar" -C "$TMPDIR/zfs-tar" .

      make -C "$WORK_GENODE/build/x86_64" \
        run/sculpt_zfs_test \
        KERNEL=hw \
        BOARD=pc \
        DEPOT_USER=genodelabs \
        CROSS_DEV_PREFIX="$CROSS_DEV_PREFIX"

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp "$WORK_GENODE/build/x86_64/var/run/sculpt_zfs_test.img" "$out/sculpt-zfs-test.img"
      runHook postInstall
    '';
  };

  runner = pkgs.writeShellApplication {
    name = "sculpt-zfs-test";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      qemu
    ];
    text = ''
      set -euo pipefail
      TMP_DIR="$(mktemp -d)"
      trap 'rm -rf "$TMP_DIR"' EXIT
      cp "${image}/sculpt-zfs-test.img" "$TMP_DIR/disk.img"
      chmod u+w "$TMP_DIR/disk.img"

      KVM_ARGS=()
      if [ -w /dev/kvm ]; then
        KVM_ARGS=(-enable-kvm -cpu Skylake-Client)
      else
        KVM_ARGS=(-cpu Skylake-Client)
      fi

      echo "Booting Sculpt OS (base-hw) + native OpenZFS 2.4.5 self-test in QEMU..."
      qemu-system-x86_64 \
        -machine q35 \
        "''${KVM_ARGS[@]}" \
        -m 2048 \
        -smp 2 \
        -drive format=raw,file="$TMP_DIR/disk.img" \
        -display none \
        -serial "file:$TMP_DIR/serial.log" \
        -no-reboot 2>/dev/null &
      QPID=$!

      for _ in $(seq 1 90); do
        if [ -f "$TMP_DIR/serial.log" ] && grep -qE 'SCULPT_OPENZFS_2_4_5_TEST_PASSED|child "init" exited' "$TMP_DIR/serial.log"; then
          sleep 1
          break
        fi
        sleep 1
      done

      kill "$QPID" 2>/dev/null || true
      wait "$QPID" 2>/dev/null || true

      cat "$TMP_DIR/serial.log"
      grep -q 'SCULPT_OPENZFS_2_4_5_TEST_PASSED' "$TMP_DIR/serial.log"
      grep -q 'child "init" exited with exit value 0' "$TMP_DIR/serial.log"
    '';
  };
in
{
  inherit image runner;
}
