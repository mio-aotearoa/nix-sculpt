# Upstream HTML5/CSS3 (`litehtml` 0.10 + bundled Gumbo) and ES2023 JavaScript
# (`quickjs-ng` 0.18.0) engines cross-compiled natively for Genode x86_64
# (`genode-x86-gcc`/`g++` + Genode `libc`/`stdcxx`, ZERO Linux kernel).
{
  pkgs,
  genodeStdenv,
}:

let
  litehtmlGenode = genodeStdenv.mkGenodePackage {
    pname = "litehtml-genode";
    version = pkgs.litehtml.version;
    src = pkgs.litehtml.src;

    nativeBuildInputs = with pkgs; [
      cmake
      ninja
    ];

    buildPhase = ''
      runHook preBuild

      genode_write_cmake_toolchain "$PWD/genode-toolchain.cmake" "-O2" "-O2"

      cmake -S . -B build -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$PWD/genode-toolchain.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=OFF \
        -DEXTERNAL_GUMBO=OFF \
        -DLITEHTML_BUILD_TESTING=OFF \
        -DCMAKE_INSTALL_PREFIX="$out"

      cmake --build build -j "$NIX_BUILD_CORES"

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib" "$out/include"
      cp build/liblitehtml.a "$out/lib/liblitehtml.a"
      cp build/src/gumbo/libgumbo.a "$out/lib/libgumbo.a"
      cp -r include/litehtml.h include/litehtml "$out/include/"
      runHook postInstall
    '';

    meta = with pkgs.lib; {
      description = "Upstream litehtml HTML5/CSS3 layout engine cross-compiled for Genode x86_64";
      homepage = "https://github.com/litehtml/litehtml";
      platforms = [ "x86_64-linux" ];
    };
  };

  quickjsGenode = genodeStdenv.mkGenodePackage {
    pname = "quickjs-ng-genode";
    version = pkgs.quickjs-ng.version;
    src = pkgs.quickjs-ng.src;
    patches = [ ../patches/quickjs-ng-genode.patch ];

    buildPhase = ''
      runHook preBuild

      mkdir -p build

      # shellcheck disable=SC2206
      CFLAGS=(
        -std=gnu11
        -O2
        -funsigned-char
        -ffunction-sections
        -fdata-sections
        -D_GNU_SOURCE
        -DQUICKJS_NG_BUILD
        -I.
        $GENODE_COMMON_FLAGS
        $GENODE_C_INC
      )

      for src in dtoa.c libregexp.c libunicode.c quickjs.c; do
        obj="build/$(basename "$src" .c).o"
        echo "CC  $src"
        "$GENODE_CC" "''${CFLAGS[@]}" -c "$src" -o "$obj"
      done

      "$GENODE_AR" rcs build/libqjs.a build/dtoa.o build/libregexp.o build/libunicode.o build/quickjs.o
      "$GENODE_RANLIB" build/libqjs.a

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib" "$out/include"
      cp build/libqjs.a "$out/lib/libqjs.a"
      cp quickjs.h "$out/include/quickjs.h"
      runHook postInstall
    '';

    meta = with pkgs.lib; {
      description = "Upstream quickjs-ng ES2023 JavaScript engine cross-compiled for Genode x86_64";
      homepage = "https://github.com/quickjs-ng/quickjs";
      platforms = [ "x86_64-linux" ];
    };
  };
in
{
  inherit litehtmlGenode quickjsGenode;
}
