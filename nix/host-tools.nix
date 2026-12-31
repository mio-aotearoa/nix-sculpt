{ pkgs }:

{
  # Host tools needed to prepare Genode ports & compile the Genode 25.05 toolchain
  toolchainBuildInputs = with pkgs; [
    autoconf269
    autogen
    automake
    bison
    bzip2
    coreutils
    diffutils
    expat
    file
    findutils
    flex
    gawk
    git
    gmp
    gnugrep
    gnumake
    gnupatch
    gnused
    gnutar
    gzip
    libtool
    m4
    ncurses
    perl
    pkg-config
    python3
    texinfo
    unzip
    which
    xz
    zlib
  ];

  # Host tools needed to build Genode/Sculpt OS images & run scripts
  sculptBuildInputs = with pkgs; [
    acpica-tools
    bc
    bison
    bzip2
    cmake
    coreutils
    cpio
    diffutils
    dosfstools
    e2fsprogs
    e2tools
    expect
    file
    findutils
    flex
    gawk
    gcc
    git
    gnugrep
    gnumake
    gnupatch
    gnupg
    gnused
    gnutar
    gptfdisk
    grub2
    grub2_efi
    gzip
    libxml2
    libxslt
    m4
    mawk
    (pkgs.writeShellScriptBin "nawk" ''exec ${pkgs.mawk}/bin/mawk "$@"'')
    mtools
    ncurses
    ninja
    openssl
    parted
    perl
    pkg-config
    python3
    rpcsvc-proto
    tcl
    unzip
    util-linux
    wget
    which
    xorriso
    xz
    yasm
    zlib
  ];

  # Additional tools convenient in the interactive devShell
  devShellExtras = with pkgs; [
    jq
    qemu
  ];
}
