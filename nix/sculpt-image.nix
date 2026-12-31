{
  pkgs,
  genodeSrc,
  genodeToolchain,
  genodeContrib,
  sculptDepot,
  kernel ? "hw",
  board ? "pc",
  arch ? "x86_64",
  depotUser ? "genodelabs",
  sculptProfileName ? null,
  sculptProfileContent ? null,
  deployHidContent ? null,
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };
  toolArch = if arch == "x86_64" then "x86" else arch;
in
pkgs.stdenv.mkDerivation {
  pname =
    "sculpt-os-${board}-${kernel}"
    + (if sculptProfileName != null then "-${sculptProfileName}" else "");
  version = "26.10.1";

  src = genodeSrc;

  nativeBuildInputs = hostTools.sculptBuildInputs ++ [
    genodeToolchain
  ];

  hardeningDisable = [ "all" ];
  dontConfigure = true;
  dontFixup = true;

  # Tcl/tool/hid requires UTF-8 locale to parse UTF-8 HID files (e.g. de_ch.chargen)
  LANG = "C.UTF-8";
  LC_ALL = "C.UTF-8";

  buildPhase = ''
        runHook preBuild

        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"

        export WORK_GENODE="$TMPDIR/genode"
        cp -r . "$WORK_GENODE"
        chmod -R u+w "$WORK_GENODE"

        # Overlay recipe hashes from our from-source sculptDepot build
        cp -r "${sculptDepot}/recipe-hashes/repos/." "$WORK_GENODE/repos/"

        # Copy grub2 port writable (image/disk copies grub2-head.img and runs mcopy on it)
        rm -rf "$WORK_GENODE/contrib" "$WORK_GENODE/depot"
        mkdir -p "$WORK_GENODE/contrib" "$WORK_GENODE/depot"
        cp -a --reflink=auto "${genodeContrib}"/grub2-* "$WORK_GENODE/contrib/"
        chmod -R u+w "$WORK_GENODE/contrib"
        cp -a --reflink=auto "${sculptDepot}/depot/." "$WORK_GENODE/depot/"
        chmod -R u+w "$WORK_GENODE/depot"

        patchShebangs "$WORK_GENODE/tool"

        ${pkgs.lib.optionalString (sculptProfileName != null && sculptProfileContent != null) ''
                cat > "$WORK_GENODE/repos/gems/sculpt/${sculptProfileName}-${board}.sculpt" <<'SCULPTEOF'
          ${sculptProfileContent}
          SCULPTEOF
        ''}

        ${pkgs.lib.optionalString (deployHidContent != null) ''
                cat > "$WORK_GENODE/repos/gems/sculpt/deploy/default" <<'DEPLOYEOF'
          ${deployHidContent}
          DEPLOYEOF
        ''}

        export CROSS_DEV_PREFIX="${genodeToolchain}/bin/genode-${toolArch}-"
        export DEPOT_DIR="$WORK_GENODE/depot"

        echo "=== Creating and configuring build directory ==="
        make -f "$WORK_GENODE/tool/create_builddir" ${arch}

        cat > "$WORK_GENODE/build/${arch}/etc/tools.conf" <<EOF
    CROSS_DEV_PREFIX = $CROSS_DEV_PREFIX
    EOF

        cat > "$WORK_GENODE/build/${arch}/etc/build.conf" <<EOF
    GENODE_DIR := $WORK_GENODE
    BASE_DIR   := \$(GENODE_DIR)/repos/base
    CONTRIB_DIR := $WORK_GENODE/contrib

    MAKE += -j$NIX_BUILD_CORES

    SPECS += ${arch}

    REPOSITORIES += \$(GENODE_DIR)/repos/base-${kernel}
    REPOSITORIES += \$(GENODE_DIR)/repos/base
    REPOSITORIES += \$(GENODE_DIR)/repos/os
    REPOSITORIES += \$(GENODE_DIR)/repos/gems
    REPOSITORIES += \$(GENODE_DIR)/repos/libports
    REPOSITORIES += \$(GENODE_DIR)/repos/ports
    REPOSITORIES += \$(GENODE_DIR)/repos/pc
    REPOSITORIES += \$(GENODE_DIR)/repos/dde_linux
    REPOSITORIES += \$(GENODE_DIR)/repos/dde_rump
    REPOSITORIES += \$(GENODE_DIR)/repos/dde_bsd

    RUN_OPT = --include boot_dir/${kernel} --include image/disk
    EOF

        echo "=== Assembling Sculpt OS bootable disk image ==="
        make -C "$WORK_GENODE/build/${arch}" \
          run/sculpt_image \
          KERNEL=${kernel} \
          BOARD=${board} \
          DEPOT=omit \
          DEPOT_USER=${depotUser} \
          ${pkgs.lib.optionalString (sculptProfileName != null) "SCULPT=${sculptProfileName}"} \
          CROSS_DEV_PREFIX="$CROSS_DEV_PREFIX"

        runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out"
    cp "$WORK_GENODE/build/${arch}/var/run/sculpt_image.img" "$out/sculpt.img"
    cp -r "$WORK_GENODE/build/${arch}/var/run/sculpt_image/boot" "$out/boot"

    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Sculpt OS 26.10.1 (${arch}, ${kernel}/${board}) bootable image compiled 100% from source with Nix";
    homepage = "https://genode.org/download/sculpt";
    platforms = [ "x86_64-linux" ];
  };
}
