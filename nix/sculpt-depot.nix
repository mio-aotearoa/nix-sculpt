{
  pkgs,
  genodeSrc,
  genodeToolchain,
  genodeContrib,
  genodeQt6Tools ? null,
  kernel ? "hw",
  board ? "pc",
  arch ? "x86_64",
  depotUser ? "genodelabs",
  extraArchives ? [ ],
  pnameSuffix ? "",
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };
  toolArch = if arch == "x86_64" then "x86" else arch;
  baseArchive = "${depotUser}/bin/${arch}/base-${kernel}-${board}";
  allArchives = [
    baseArchive
    "${depotUser}/pkg/${arch}/sculpt"
    "${depotUser}/pkg/${arch}/sculpt_drivers-${board}"
  ]
  ++ extraArchives;
in
pkgs.stdenv.mkDerivation {
  pname = "sculpt-depot${pnameSuffix}-${board}-${kernel}";
  version = "26.10.1";

  src = genodeSrc;

  nativeBuildInputs =
    hostTools.sculptBuildInputs
    ++ [
      genodeToolchain
    ]
    ++ pkgs.lib.optional (genodeQt6Tools != null) genodeQt6Tools;

  hardeningDisable = [ "all" ];
  dontConfigure = true;
  dontFixup = true;

  LANG = "C.UTF-8";
  LC_ALL = "C.UTF-8";

  buildPhase = ''
    runHook preBuild

    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"

    # Set up writable Genode workspace with writable contrib/
    export WORK_GENODE="$TMPDIR/genode"
    cp -r . "$WORK_GENODE"
    chmod -R u+w "$WORK_GENODE"
    rm -rf "$WORK_GENODE/contrib"
    cp -a --reflink=auto "${genodeContrib}" "$WORK_GENODE/contrib"
    chmod -R u+w "$WORK_GENODE/contrib"

    patchShebangs "$WORK_GENODE/tool"
    for linux_scripts in "$WORK_GENODE"/contrib/linux-*/src/linux/scripts; do
      if [ -d "$linux_scripts" ]; then
        patchShebangs "$linux_scripts"
      fi
    done

    ${pkgs.lib.optionalString (genodeQt6Tools != null) ''
      sed -i 's|^QT_TOOLS_DIR = .*|QT_TOOLS_DIR ?= ${genodeQt6Tools}|' \
        "$WORK_GENODE/repos/libports/lib/import/import-qt6.inc"
    ''}

    export CROSS_DEV_PREFIX="${genodeToolchain}/bin/genode-${toolArch}-"
    export DEPOT_DIR="$WORK_GENODE/depot"
    mkdir -p "$DEPOT_DIR"

    echo "=== Building Sculpt OS 26.10.1 depot archives from source ==="
    make -f "$WORK_GENODE/tool/depot/create" \
      -j"$NIX_BUILD_CORES" \
      UPDATE_VERSIONS=1 \
      CROSS_DEV_PREFIX="$CROSS_DEV_PREFIX" \
      ${pkgs.lib.concatStringsSep " \\\n      " allArchives}

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/depot" "$out/recipe-hashes"
    cp -a "$WORK_GENODE/depot/." "$out/depot/"
    rm -rf "$out/depot/var"

    # Preserve updated recipe hash files from UPDATE_VERSIONS=1 so downstream
    # sculpt_image builds resolve the exact archive versions in $out/depot.
    (
      cd "$WORK_GENODE"
      find repos -path '*/recipes/*/*/hash' -print0 | while IFS= read -r -d "" hf; do
        mkdir -p "$out/recipe-hashes/$(dirname "$hf")"
        cp "$hf" "$out/recipe-hashes/$hf"
      done
    )

    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Sculpt OS 26.10.1 (${arch}, ${kernel}/${board}) depot compiled 100% from source";
    homepage = "https://genode.org/download/sculpt";
    platforms = [ "x86_64-linux" ];
  };
}
