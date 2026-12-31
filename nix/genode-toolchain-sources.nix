# Shared upstream GNU toolchain tarballs & offline wget shim for Genode 25.05 / Sculpt 26.10.1
# Reused by both the Linux->Genode cross-toolchain (`nix/genode-toolchain.nix`) and the
# native Genode->Genode self-hosting toolchain (`nix/genode-native-toolchain.nix`).
{ pkgs }:

let
  binutilsTarball = pkgs.fetchurl {
    url = "https://ftp.gnu.org/gnu/binutils/binutils-2.44.tar.xz";
    sha256 = "ce2017e059d63e67ddb9240e9d4ec49c2893605035cd60e92ad53177f4377237";
  };

  gccTarball = pkgs.fetchurl {
    url = "https://ftp.gnu.org/gnu/gcc/gcc-14.2.0/gcc-14.2.0.tar.xz";
    sha256 = "a7b39bc69cbf9e25826c5a60ab26477001f7c08d85cec04bc0e29cabed6f3cc9";
  };

  gdbTarball = pkgs.fetchurl {
    url = "https://ftp.gnu.org/gnu/gdb/gdb-16.3.tar.xz";
    sha256 = "bcfcd095528a987917acf9fff3f1672181694926cc18d609c99d0042c00224c5";
  };

  gccPrereqs = [
    {
      name = "gmp-6.2.1.tar.bz2";
      src = pkgs.fetchurl {
        url = "https://gcc.gnu.org/pub/gcc/infrastructure/gmp-6.2.1.tar.bz2";
        hash = "sha256-6ukya+tBWMOG45o1aBgDG9KPMSTPkV+MWx3Ex6NrTXw=";
      };
    }
    {
      name = "mpfr-4.1.0.tar.bz2";
      src = pkgs.fetchurl {
        url = "https://gcc.gnu.org/pub/gcc/infrastructure/mpfr-4.1.0.tar.bz2";
        hash = "sha256-/s7S1DDdWpeAX6KJ/tP8j/KwlMAtBSh/1hM+fx8OySY=";
      };
    }
    {
      name = "mpc-1.2.1.tar.gz";
      src = pkgs.fetchurl {
        url = "https://gcc.gnu.org/pub/gcc/infrastructure/mpc-1.2.1.tar.gz";
        hash = "sha256-F1A9LDld/PEGtiLcFCaDwRmUMdCVNnxqrLpu7DA0BFk=";
      };
    }
    {
      name = "isl-0.24.tar.bz2";
      src = pkgs.fetchurl {
        url = "https://gcc.gnu.org/pub/gcc/infrastructure/isl-0.24.tar.bz2";
        hash = "sha256-/PeN2WVsEOuM+fvV9ZoLawE4YgX+GTSzsoegoYmBRcA=";
      };
    }
    {
      name = "gettext-0.22.tar.gz";
      src = pkgs.fetchurl {
        url = "https://ftp.gnu.org/pub/gnu/gettext/gettext-0.22.tar.gz";
        hash = "sha256-SfCJvhG0kBcLvwntL1Hl9Rd/Vb5MxmUEpYYYIOD7Bqs=";
      };
    }
  ];

  offlineWget = pkgs.writeShellScriptBin "wget" ''
    set -euo pipefail
    out=""
    url=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        -O|--output-document)
          out="$2"
          shift 2
          ;;
        -O*)
          out="''${1#-O}"
          shift
          ;;
        --output-document=*)
          out="''${1#--output-document=}"
          shift
          ;;
        -*)
          shift
          ;;
        *)
          url="$1"
          shift
          ;;
      esac
    done
    base="$(basename "$url")"
    if [ -n "''${GCC_PREREQS_DIR:-}" ] && [ -f "$GCC_PREREQS_DIR/$base" ]; then
      if [ -n "$out" ]; then
        cp "$GCC_PREREQS_DIR/$base" "$out"
      else
        cp "$GCC_PREREQS_DIR/$base" "./$base"
      fi
      exit 0
    fi
    echo "offline wget shim: unexpected uncached download requested: $url" >&2
    exit 1
  '';
in
{
  inherit
    binutilsTarball
    gccTarball
    gdbTarball
    gccPrereqs
    offlineWget
    ;
}
