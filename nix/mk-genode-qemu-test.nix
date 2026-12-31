# Reusable live QEMU/KVM Genode `base-hw` test image + runner builder
#
# Assembles a minimal Genode `base-hw` bootable disk image from a `.run` script
# and extra boot archives (e.g., tarballs placed in `$WORK_GENODE/build/x86_64/bin`),
# then produces a QEMU/KVM serial runner that checks for a required marker string
# and clean `child "init" exited with exit value 0`.
{
  pkgs,
  genodeSrc,
  genodeToolchain,
  genodeContrib,
  sculptDesktopDepot,
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };
in
{
  name,
  runName,
  runScript,
  prepareBinPhase ? "",
  passMarker ? null,
  passMarkers ? if passMarker != null then [ passMarker ] else [ ],
  requireInitExit ? true,
  banner ? "Booting Sculpt OS (base-hw) test '${name}' in QEMU...",
  ramMB ? 2048,
  smp ? 2,
  timeoutSeconds ? 90,
}:

let
  image = pkgs.stdenv.mkDerivation {
    pname = "${name}-image";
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
      cp "${runScript}" "$WORK_GENODE/repos/gems/run/${runName}.run"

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

      mkdir -p "$WORK_GENODE/build/x86_64/bin"
      ${prepareBinPhase}

      make -C "$WORK_GENODE/build/x86_64" \
        "run/${runName}" \
        KERNEL=hw \
        BOARD=pc \
        DEPOT_USER=genodelabs \
        CROSS_DEV_PREFIX="$CROSS_DEV_PREFIX"

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp "$WORK_GENODE/build/x86_64/var/run/${runName}.img" "$out/${name}.img"
      runHook postInstall
    '';
  };

  runner = pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      qemu
    ];
    text = ''
      set -euo pipefail
      TMP_DIR="$(mktemp -d)"
      trap 'rm -rf "$TMP_DIR"' EXIT
      cp "${image}/${name}.img" "$TMP_DIR/disk.img"
      chmod u+w "$TMP_DIR/disk.img"

      KVM_ARGS=()
      if [ -w /dev/kvm ]; then
        KVM_ARGS=(-enable-kvm -cpu Skylake-Client)
      else
        KVM_ARGS=(-cpu Skylake-Client)
      fi

      echo "${banner}"
      qemu-system-x86_64 \
        -machine q35 \
        "''${KVM_ARGS[@]}" \
        -m ${toString ramMB} \
        -smp ${toString smp} \
        -drive format=raw,file="$TMP_DIR/disk.img" \
        -display none \
        -serial "file:$TMP_DIR/serial.log" \
        -no-reboot 2>/dev/null &
      QPID=$!

      for _ in $(seq 1 ${toString timeoutSeconds}); do
        if [ -f "$TMP_DIR/serial.log" ]; then
          if grep -qE 'exited with exit value [1-9]|Error: illegal (READ|WRITE)' "$TMP_DIR/serial.log"; then
            sleep 1
            break
          fi
          ALL_OK=1
          ${pkgs.lib.concatMapStringsSep "\n" (m: ''
            if ! grep -qF '${m}' "$TMP_DIR/serial.log"; then
              ALL_OK=0
            fi
          '') (passMarkers ++ pkgs.lib.optional requireInitExit ''child "init" exited with exit value 0'')}
          if [ "$ALL_OK" = "1" ]; then
            sleep 1
            break
          fi
        fi
        sleep 1
      done

      kill "$QPID" 2>/dev/null || true
      wait "$QPID" 2>/dev/null || true

      cat "$TMP_DIR/serial.log"
      ${pkgs.lib.concatMapStringsSep "\n" (m: ''
        grep -qF '${m}' "$TMP_DIR/serial.log"
      '') (passMarkers ++ pkgs.lib.optional requireInitExit ''child "init" exited with exit value 0'')}
    '';
  };
in
{
  inherit image runner;
}
