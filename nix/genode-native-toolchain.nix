# Build Genode's official native Sculpt OS compiler & linker (`binutils_x86` 2.44 +
# `gcc_x86` 14.2.0 C/C++) 100% from source offline for `x86_64-genode`.
#
# Runs directly on Genode's `base-hw` microkernel (`ld.lib.so` + `posix.lib.so` + `libc` +
# `stdcxx`) so Sculpt OS can compile C/C++17/Qt6 desktop applications like `sculpt-telegram`
# natively without any Linux kernel or VM!
{
  pkgs,
  genodeSrc,
  genodeToolchain,
  sculptDesktopDepot,
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };
  tcSources = import ./genode-toolchain-sources.nix { inherit pkgs; };
in
pkgs.gcc14Stdenv.mkDerivation {
  pname = "genode-native-toolchain-x86_64";
  version = "14.2.0";
  src = genodeSrc;

  nativeBuildInputs = [
    tcSources.offlineWget
    genodeToolchain
  ]
  ++ hostTools.sculptBuildInputs
  ++ hostTools.toolchainBuildInputs;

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

    # Seed depot with our already-built sculptDesktopDepot (libc, posix, stdcxx, noux, etc.)
    cp -r "${sculptDesktopDepot}/recipe-hashes/repos/." "$WORK_GENODE/repos/"
    rm -rf "$WORK_GENODE/contrib" "$WORK_GENODE/depot"
    mkdir -p "$WORK_GENODE/contrib" "$WORK_GENODE/depot"
    cp -a --reflink=auto "${sculptDesktopDepot}/depot/." "$WORK_GENODE/depot/"
    chmod -R u+w "$WORK_GENODE/depot"

    patchShebangs "$WORK_GENODE/tool"

    # Populate offline download cache & GCC prereqs for `prepare_port binutils gcc`
    export GENODE_CONTRIB_CACHE="$TMPDIR/contrib-cache"
    mkdir -p "$GENODE_CONTRIB_CACHE"
    ln -s "${tcSources.binutilsTarball}" "$GENODE_CONTRIB_CACHE/ce2017e059d63e67ddb9240e9d4ec49c2893605035cd60e92ad53177f4377237_binutils-2.44.tar.xz"
    ln -s "${tcSources.gccTarball}" "$GENODE_CONTRIB_CACHE/a7b39bc69cbf9e25826c5a60ab26477001f7c08d85cec04bc0e29cabed6f3cc9_gcc-14.2.0.tar.xz"

    export GCC_PREREQS_DIR="$TMPDIR/gcc-prereqs"
    mkdir -p "$GCC_PREREQS_DIR"
    ${pkgs.lib.concatMapStringsSep "\n" (p: ''
      ln -s "${p.src}" "$GCC_PREREQS_DIR/${p.name}"
    '') tcSources.gccPrereqs}

    # Disable gprofng in binutils 2.44 (unused on Genode)
    sed -i 's|--disable-nls|--disable-nls --disable-gprofng|' \
      "$WORK_GENODE/repos/ports/src/noux-pkg/binutils/target.inc"

    echo "=== [1/2] Preparing binutils 2.44 and gcc 14.2.0 ports offline ==="
    "$WORK_GENODE/tool/ports/prepare_port" binutils gcc CHECK_HASH=no

    export CROSS_DEV_PREFIX="${genodeToolchain}/bin/genode-x86-"
    export DEPOT_DIR="$WORK_GENODE/depot"

    echo "=== [2/2] Cross-compiling native Sculpt OS binutils_x86 and gcc_x86 (x86_64-genode) ==="
    make -f "$WORK_GENODE/tool/depot/create" \
      -j"$NIX_BUILD_CORES" \
      UPDATE_VERSIONS=1 \
      CROSS_DEV_PREFIX="$CROSS_DEV_PREFIX" \
      genodelabs/bin/x86_64/binutils_x86 \
      genodelabs/bin/x86_64/gcc_x86

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/depot" "$out/tar" "$out/recipe-hashes"

    BINUTILS_DIR="$(find "$WORK_GENODE/depot/genodelabs/bin/x86_64/binutils_x86" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    GCC_DIR="$(find "$WORK_GENODE/depot/genodelabs/bin/x86_64/gcc_x86" -mindepth 1 -maxdepth 1 -type d | head -n1)"

    BINUTILS_TAR="$(find "$BINUTILS_DIR" -maxdepth 1 -name '*.tar' | head -n1)"
    GCC_TAR="$(find "$GCC_DIR" -maxdepth 1 -name '*.tar' | head -n1)"
    cp -a "$BINUTILS_TAR" "$out/tar/binutils_x86.tar"
    cp -a "$GCC_TAR" "$out/tar/gcc_x86.tar"

    # Also export full depot archives so Sculpt images/run scripts can consume them directly
    for kind in bin/x86_64 src; do
      for pkg in binutils_x86 gcc_x86; do
        if [ -d "$WORK_GENODE/depot/genodelabs/$kind/$pkg" ]; then
          mkdir -p "$out/depot/genodelabs/$kind"
          cp -a "$WORK_GENODE/depot/genodelabs/$kind/$pkg" "$out/depot/genodelabs/$kind/"
        fi
      done
    done

    ls -lh "$out/tar/"
    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Native Sculpt OS GCC 14.2.0 + Binutils 2.44 toolchain (binutils_x86 + gcc_x86 for x86_64-genode)";
    homepage = "https://genode.org/";
    license = licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
  };
}
