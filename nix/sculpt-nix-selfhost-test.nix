# Live QEMU/KVM self-hosting test for Sculpt OS + native Nix 2.35 (x86_64-genode)
#
# Builds a minimal Genode base-hw bootable image containing:
#   - Genode base-hw microkernel + Sculpt POSIX subsystem (init, vfs, cached_fs_rom,
#     vfs_pipe, vfs_jitterentropy, bash-minimal, coreutils-minimal, tclsh, hid)
#   - Our cross-compiled upstream Nix 2.35.6 (`x86_64-genode`) at /bin/nix
#   - Real upstream nixpkgs/lib, amjoseph/infuse.nix, nix/hid.nix, all 18 svcs/by-name/*,
#     Genode's deploy.hsd schema, and scripts/sculpt-selfhost-closure.nix
#
# When booted in QEMU/KVM with `-serial stdio`, Sculpt OS executes `/bin/nix` natively
# (ZERO Linux kernel!) to evaluate and build a real schema-validated Sculpt OS system
# closure directly into `/nix/store` inside Sculpt OS.
{
  pkgs,
  genodeSrc,
  genodeToolchain,
  genodeContrib,
  sculptDesktopDepot,
  nixGenode,
  infuseSrc,
  nixpkgsSrc,
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };

  runTestScript = pkgs.writeText "run-sculpt-nix-test.sh" ''
    export PATH=/bin
    export HOME=/nix/home
    export TMPDIR=/tmp
    export NIX_CONF_DIR=/etc/nix
    export LANG=C.UTF-8
    export LC_ALL=C.UTF-8

    echo "=== [0/4] Inspecting /dev in Sculpt OS VFS ==="
    /bin/ls -la /dev

    echo "=== [1/4] Native Nix version on Sculpt OS (base-hw) ==="
    /bin/nix --version || { echo "FAIL: nix --version ($?)"; exit 1; }

    echo "=== [2/4] Native Nix evaluator (builtins.currentSystem) ==="
    SYS=$(/bin/nix eval --impure --raw --expr 'builtins.currentSystem') || { echo "FAIL: nix eval ($?)"; exit 1; }
    echo "NIX_CURRENT_SYSTEM=$SYS"

    echo "=== [3/4] Building Sculpt OS system closure with Nix inside Sculpt OS ==="
    OUT=$(/bin/nix build -L --no-link --print-out-paths -f /src/nix-sculpt/build-closure.nix) || { echo "FAIL: nix build ($?)"; exit 1; }
    echo "BUILT_SCULPT_CLOSURE=$OUT"

    echo "=== [4/4] Inspecting built Sculpt system closure in /nix/store ==="
    /bin/nix path-info "$OUT" || { echo "FAIL: nix path-info ($?)"; exit 1; }
    /bin/ls -la "$OUT" "$OUT/config/26.10"
    /bin/cat "$OUT/manifest.json"
    echo ""
    echo "--- generated deploy HID (validated by /bin/tclsh /bin/hid check inside derivation!) ---"
    /bin/cat "$OUT/config/26.10/deploy"
    echo "=== SCULPT_NIX_SELFHOST_TEST_PASSED ==="
  '';

  genodeRunScript = pkgs.writeText "sculpt_nix_selfhost.run" ''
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
                      [depot_user]/src/vfs \
                      [depot_user]/src/vfs_pipe \
                      [depot_user]/src/vfs_jitterentropy \
                      [depot_user]/src/cached_fs_rom \
                      [depot_user]/src/bash-minimal \
                      [depot_user]/src/coreutils-minimal \
                      [depot_user]/src/tclsh \
                      [depot_user]/raw/hid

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

    + start vfs | caps: 4000 | ram: 768M
      + provides | + service File_system
      + config
      | + vfs
      | | + tar bash-minimal.tar
      | | + tar coreutils-minimal.tar
      | | + tar tclsh.tar
      | | + tar hid.tar
      | | + tar nix-genode.tar
      | | + tar sculpt-src.tar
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

    + start vfs_rom | caps: 1000 | ram: 128M
      + binary cached_fs_rom
      + provides | + service ROM
      + config
      + route
        + service File_system | + child vfs
        + any-service         | + parent

    + start /bin/bash | caps: 16000 | ram: 1800M
      + exit | propagate: yes
      + config
      | + libc
      |   stdin: /dev/null | stdout: /dev/log | stderr: /dev/log
      |   rtc:   /dev/rtc  | pipe:   /pipe    | rng: /dev/urandom
      |   fork_ram: 128M   | fork_caps: 600
      | | + pthread | placement: single-cpu
      | + vfs | + fs
      | + arg | value: bash
      | + arg | value: /src/nix-sculpt/run-test.sh
      | + env PATH  | : /bin
      | + env HOME  | : /nix/home
      | + env SHELL | : /bin/bash
      + route
        + service File_system                    | + child vfs
        + service ROM | label_suffix: .lib.so    | + parent
        + service ROM | label_last:   /bin/bash  | + child vfs_rom
        + service ROM | label_prefix: /bin       | + child vfs_rom
        + service ROM | label_prefix: /nix/store | + child vfs_rom
        + any-service
          + parent
          + any-child
    -
    }

    build_boot_image { nix-genode.tar sculpt-src.tar }
  '';

  image = pkgs.stdenv.mkDerivation {
    pname = "sculpt-nix-selfhost-test-image";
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
      cp "${genodeRunScript}" "$WORK_GENODE/repos/gems/run/sculpt_nix_selfhost.run"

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

      # Prepare nix-genode.tar (bin/nix + symlinks bin/sh, bin/nix-*)
      mkdir -p "$TMPDIR/nix-tar/bin"
      cp "${nixGenode}/bin/nix" "$TMPDIR/nix-tar/bin/nix"
      chmod 0755 "$TMPDIR/nix-tar/bin/nix"
      ln -s bash "$TMPDIR/nix-tar/bin/sh"
      for cmd in nix-build nix-instantiate nix-store nix-env nix-hash; do
        ln -s nix "$TMPDIR/nix-tar/bin/$cmd"
      done

      # Prepare sculpt-src.tar (real nixpkgs/lib, infuse.nix, hid.nix, svcs/by-name, deploy.hsd, test scripts)
      mkdir -p "$TMPDIR/src-tar/src/nix-sculpt/nix"
      cp -r "${nixpkgsSrc}/lib" "$TMPDIR/src-tar/src/nix-sculpt/nixpkgs-lib"
      cp -r "${infuseSrc}" "$TMPDIR/src-tar/src/nix-sculpt/infuse"
      cp "${./hid.nix}" "$TMPDIR/src-tar/src/nix-sculpt/nix/hid.nix"
      cp -r "${../svcs}" "$TMPDIR/src-tar/src/nix-sculpt/svcs"
      cp "$WORK_GENODE/repos/gems/src/app/depot_deploy/deploy.hsd" "$TMPDIR/src-tar/src/nix-sculpt/deploy.hsd"
      cp "${../scripts/sculpt-selfhost-closure.nix}" "$TMPDIR/src-tar/src/nix-sculpt/build-closure.nix"
      cp "${runTestScript}" "$TMPDIR/src-tar/src/nix-sculpt/run-test.sh"
      chmod -R u+w "$TMPDIR/src-tar"
      chmod 0755 "$TMPDIR/src-tar/src/nix-sculpt/run-test.sh"

      mkdir -p "$WORK_GENODE/build/x86_64/bin"
      tar -cf "$WORK_GENODE/build/x86_64/bin/nix-genode.tar" -C "$TMPDIR/nix-tar" .
      tar -cf "$WORK_GENODE/build/x86_64/bin/sculpt-src.tar" -C "$TMPDIR/src-tar" .

      make -C "$WORK_GENODE/build/x86_64" \
        run/sculpt_nix_selfhost \
        KERNEL=hw \
        BOARD=pc \
        DEPOT_USER=genodelabs \
        CROSS_DEV_PREFIX="$CROSS_DEV_PREFIX"

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp "$WORK_GENODE/build/x86_64/var/run/sculpt_nix_selfhost.img" "$out/sculpt-nix-selfhost.img"
      runHook postInstall
    '';
  };
  runner = pkgs.writeShellApplication {
    name = "sculpt-nix-selfhost-test";
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      qemu
    ];
    text = ''
      set -euo pipefail
      TMP_DIR="$(mktemp -d)"
      trap 'rm -rf "$TMP_DIR"' EXIT
      cp "${image}/sculpt-nix-selfhost.img" "$TMP_DIR/disk.img"
      chmod u+w "$TMP_DIR/disk.img"

      KVM_ARGS=()
      if [ -w /dev/kvm ]; then
        KVM_ARGS=(-enable-kvm -cpu Skylake-Client)
      else
        KVM_ARGS=(-cpu Skylake-Client)
      fi

      echo "Booting Sculpt OS (base-hw) + native Nix 2.35 self-hosting closure build in QEMU..."
      qemu-system-x86_64 \
        -machine q35 \
        "''${KVM_ARGS[@]}" \
        -m 3584 \
        -smp 2 \
        -drive format=raw,file="$TMP_DIR/disk.img" \
        -display none \
        -serial "file:$TMP_DIR/serial.log" \
        -no-reboot 2>/dev/null &
      QPID=$!

      for _ in $(seq 1 120); do
        if [ -f "$TMP_DIR/serial.log" ] && grep -qE 'SCULPT_NIX_SELFHOST_TEST_PASSED|child "init" exited' "$TMP_DIR/serial.log"; then
          sleep 1
          break
        fi
        sleep 1
      done

      kill "$QPID" 2>/dev/null || true
      wait "$QPID" 2>/dev/null || true

      cat "$TMP_DIR/serial.log"
      grep -q 'SCULPT_NIX_SELFHOST_TEST_PASSED' "$TMP_DIR/serial.log"
      grep -q 'child "init" exited with exit value 0' "$TMP_DIR/serial.log"
    '';
  };
in
{
  inherit image runner;
}
