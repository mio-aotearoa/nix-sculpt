{
  pkgs,
  genodeSrc,
  platform ? "x86",
  enableFeatures ? "c c++",
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };
  tcSources = import ./genode-toolchain-sources.nix { inherit pkgs; };
  inherit (tcSources)
    binutilsTarball
    gccTarball
    gdbTarball
    gccPrereqs
    offlineWget
    ;
in
pkgs.gcc14Stdenv.mkDerivation {
  pname = "genode-toolchain-${platform}";
  version = "25.05";

  src = genodeSrc;

  nativeBuildInputs = hostTools.toolchainBuildInputs ++ [
    offlineWget
  ];

  buildInputs = with pkgs; [
    expat
    gmp
    ncurses
    zlib
  ];

  # Genode's tool_chain builds a bootstrap GCC and then cross-GCC with custom flags.
  # Nix hardening flags interfere with freestanding/bootstrap compiler builds.
  hardeningDisable = [ "all" ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"

    # Provide a writable copy of the minimal Genode files needed by tool/tool_chain & prepare_port
    export WORK_GENODE="$TMPDIR/genode"
    mkdir -p "$WORK_GENODE/repos/ports/ports" "$WORK_GENODE/repos/ports/src/noux-pkg"
    cp -r tool "$WORK_GENODE/tool"
    cp repos/ports/ports/binutils.port repos/ports/ports/binutils.hash "$WORK_GENODE/repos/ports/ports/"
    cp repos/ports/ports/gcc.port repos/ports/ports/gcc.hash "$WORK_GENODE/repos/ports/ports/"
    cp repos/ports/ports/gdb.port repos/ports/ports/gdb.hash "$WORK_GENODE/repos/ports/ports/"
    cp -r repos/ports/src/noux-pkg/binutils "$WORK_GENODE/repos/ports/src/noux-pkg/"
    cp -r repos/ports/src/noux-pkg/gcc "$WORK_GENODE/repos/ports/src/noux-pkg/"
    cp -r repos/ports/src/noux-pkg/gdb "$WORK_GENODE/repos/ports/src/noux-pkg/"
    chmod -R u+w "$WORK_GENODE"

    # Populate Genode's native download cache (GENODE_CONTRIB_CACHE)
    export GENODE_CONTRIB_CACHE="$TMPDIR/contrib-cache"
    mkdir -p "$GENODE_CONTRIB_CACHE"
    ln -s "${binutilsTarball}" "$GENODE_CONTRIB_CACHE/ce2017e059d63e67ddb9240e9d4ec49c2893605035cd60e92ad53177f4377237_binutils-2.44.tar.xz"
    ln -s "${gccTarball}" "$GENODE_CONTRIB_CACHE/a7b39bc69cbf9e25826c5a60ab26477001f7c08d85cec04bc0e29cabed6f3cc9_gcc-14.2.0.tar.xz"
    ln -s "${gdbTarball}" "$GENODE_CONTRIB_CACHE/bcfcd095528a987917acf9fff3f1672181694926cc18d609c99d0042c00224c5_gdb-16.3.tar.xz"

    # Populate GCC prerequisite tarballs for our offline wget shim
    export GCC_PREREQS_DIR="$TMPDIR/gcc-prereqs"
    mkdir -p "$GCC_PREREQS_DIR"
    ${pkgs.lib.concatMapStringsSep "\n" (p: ''
      ln -s "${p.src}" "$GCC_PREREQS_DIR/${p.name}"
    '') gccPrereqs}

    # Patch shebangs in Genode tools inside our writable copy
    patchShebangs "$WORK_GENODE/tool"

    # Disable gprofng in binutils 2.44 (unused by Genode; fails to compile against glibc 2.43+ C23 _Generic strstr)
    sed -i 's/^BINUTILS_BOOTSTRAP_CONFIG += /BINUTILS_BOOTSTRAP_CONFIG += --disable-gprofng /' "$WORK_GENODE/tool/tool_chain"
    sed -i 's/^BINUTILS_CONFIG += $(COMMON_CONFIG)/BINUTILS_CONFIG += $(COMMON_CONFIG) --disable-gprofng/' "$WORK_GENODE/tool/tool_chain"

    # Skip the redundant Ubuntu bootstrap compiler stage: we already run under Nixpkgs'
    # gcc14Stdenv (GCC 14 with proper NixOS glibc/RPATH linking). Genode's patched
    # cross binutils-2.44 and cross gcc-14.2.0 are still built 100% from source with
    # Genode's exact configure and target flags.
    sed -i 's/\$(GCC_BOOTSTRAP_INSTALLED_BINARIES)//g' "$WORK_GENODE/tool/tool_chain"

    # Run Genode's own tool_chain script completely offline and without sudo
    make -f "$WORK_GENODE/tool/tool_chain" ${platform} \
      SUDO= \
      VERBOSE= \
      MAKE_JOBS="$NIX_BUILD_CORES" \
      ENABLE_FEATURES="${enableFeatures}" \
      BUILD_LOCATION="$TMPDIR/tc-build" \
      INSTALL_LOCATION="$out"

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    # tool/tool_chain already installed directly into $out during buildPhase
    test -x "$out/bin/genode-${platform}-gcc"
    test -x "$out/bin/genode-${platform}-g++"
    test -x "$out/bin/genode-${platform}-ld"
    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Genode OS Framework 25.05 cross-compilation toolchain (${platform}) built from source";
    homepage = "https://genode.org/download/tool-chain";
    license = licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
  };
}
