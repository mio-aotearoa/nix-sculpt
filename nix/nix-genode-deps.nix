# Cross-compiled C/C++ dependency sysroot for running upstream Nix 2.35 natively on Sculpt OS (Genode x86_64)
#
# Built 100% from source as modular per-library Nix derivations joined into a single
# pkg-config sysroot (`$out/{include,lib,lib/pkgconfig}`) reusing Genode's already-compiled
# `libc`, `stdcxx`, `openssl-minimal`, `curl-minimal`, `libarchive`, `zlib`, and `liblzma`.
{
  pkgs,
  genodeStdenv,
}:

let
  # 1. libblake3 (1.8.8)
  libblake3 = genodeStdenv.mkGenodePackage {
    pname = "genode-libblake3";
    version = pkgs.libblake3.version;
    src = pkgs.libblake3.src;
    nativeBuildInputs = with pkgs; [
      cmake
      ninja
    ];

    buildPhase = ''
      runHook preBuild
      genode_write_cmake_toolchain "$TMPDIR/tc.cmake"
      mkdir -p build && cd build
      cmake -GNinja \
        -DCMAKE_TOOLCHAIN_FILE="$TMPDIR/tc.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$out" \
        -DBUILD_SHARED_LIBS=OFF \
        -DBLAKE3_SIMD_TYPE=none \
        ../c
      ninja -j"$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      ninja install
      runHook postInstall
    '';
  };

  # 2. brotli (1.2.1)
  brotli = genodeStdenv.mkGenodePackage {
    pname = "genode-brotli";
    version = pkgs.brotli.version;
    src = pkgs.brotli.src;
    nativeBuildInputs = with pkgs; [
      cmake
      ninja
    ];

    buildPhase = ''
      runHook preBuild
      genode_write_cmake_toolchain "$TMPDIR/tc.cmake"
      mkdir -p build && cd build
      cmake -GNinja \
        -DCMAKE_TOOLCHAIN_FILE="$TMPDIR/tc.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$out" \
        -DBUILD_SHARED_LIBS=OFF \
        -DBROTLI_DISABLE_TESTS=ON \
        -DBROTLI_BUILD_TOOLS=OFF \
        ..
      ninja -j"$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      ninja install
      runHook postInstall
    '';
  };

  # 3. zstd (1.6.0)
  zstd = genodeStdenv.mkGenodePackage {
    pname = "genode-zstd";
    version = pkgs.zstd.version;
    src = pkgs.zstd.src;
    nativeBuildInputs = with pkgs; [
      cmake
      ninja
    ];

    buildPhase = ''
      runHook preBuild
      genode_write_cmake_toolchain "$TMPDIR/tc.cmake"
      mkdir -p build && cd build
      cmake -GNinja \
        -DCMAKE_TOOLCHAIN_FILE="$TMPDIR/tc.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$out" \
        -DZSTD_BUILD_SHARED=OFF \
        -DZSTD_BUILD_STATIC=ON \
        -DZSTD_BUILD_PROGRAMS=OFF \
        -DZSTD_BUILD_TESTS=OFF \
        ../build/cmake
      ninja -j"$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      ninja install
      runHook postInstall
    '';
  };

  # 4. bzip2 (1.0.8) — needed by boost_iostreams
  bzip2 = genodeStdenv.mkGenodePackage {
    pname = "genode-bzip2";
    version = pkgs.bzip2.version;
    src = pkgs.bzip2.src;

    buildPhase = ''
      runHook preBuild
      OBJS=""
      for f in blocksort.c huffman.c crctable.c randtable.c compress.c decompress.c bzlib.c; do
        "$GENODE_CC" $GENODE_COMMON_FLAGS $GENODE_C_INC -O2 -D_FILE_OFFSET_BITS=64 -c "$f" -o "$f.o"
        OBJS="$OBJS $f.o"
      done
      "$GENODE_AR" rcs libbz2.a $OBJS
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib" "$out/include"
      cp libbz2.a "$out/lib/"
      cp bzlib.h "$out/include/"
      runHook postInstall
    '';
  };

  # 5. sqlite3 (3.46.1 amalgamation, already proven on Genode libc)
  sqlite = genodeStdenv.mkGenodePackage {
    pname = "genode-sqlite";
    version = "3.46.1";
    src = "${pkgs.tdlib.src}/sqlite";

    buildPhase = ''
      runHook preBuild
      mkdir -p build
      # Restore standard sqlite3_* symbol names from TDLib's tdsqlite3_* prefix
      sed 's/tdsqlite3/sqlite3/g' sqlite/sqlite3.c > build/sqlite3.c
      sed 's/tdsqlite3/sqlite3/g' sqlite/sqlite3.h > build/sqlite3.h
      sed 's/tdsqlite3/sqlite3/g' sqlite/sqlite3ext.h > build/sqlite3ext.h
      "$GENODE_CC" $GENODE_COMMON_FLAGS $GENODE_C_INC -O2 \
        -Ibuild \
        -DSQLITE_OS_UNIX=1 \
        -DSQLITE_THREADSAFE=1 \
        -DSQLITE_OMIT_LOAD_EXTENSION=1 \
        -DSQLITE_ENABLE_FTS5=1 \
        -DSQLITE_ENABLE_JSON1=1 \
        -c build/sqlite3.c -o build/sqlite3.o
      "$GENODE_AR" rcs build/libsqlite3.a build/sqlite3.o
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/pkgconfig" "$out/include"
      cp build/libsqlite3.a "$out/lib/"
      cp build/sqlite3.h build/sqlite3ext.h "$out/include/"
      printf '%s\n' \
        "prefix=$out" \
        'libdir=''${prefix}/lib' \
        'includedir=''${prefix}/include' \
        'Name: SQLite' \
        'Description: SQL database engine (Genode x86_64)' \
        'Version: 3.46.1' \
        'Libs: -L''${libdir} -lsqlite3' \
        'Cflags: -I''${includedir}' \
        > "$out/lib/pkgconfig/sqlite3.pc"
      runHook postInstall
    '';
  };

  # 6. editline (1.17.1) — 3 C files for interactive Nix REPL
  editline = genodeStdenv.mkGenodePackage {
    pname = "genode-editline";
    version = pkgs.editline.version;
    src = pkgs.editline.src;

    buildPhase = ''
      runHook preBuild
      printf '%s\n' \
        '#define HAVE_STDINT_H 1' \
        '#define HAVE_STDLIB_H 1' \
        '#define HAVE_STRING_H 1' \
        '#define HAVE_STRINGS_H 1' \
        '#define HAVE_UNISTD_H 1' \
        '#define HAVE_TERMIOS_H 1' \
        '#define HAVE_TCGETATTR 1' \
        '#define HAVE_SIGNAL_H 1' \
        '#define HAVE_STRDUP 1' \
        '#define HAVE_STRCHR 1' \
        '#define HAVE_STRRCHR 1' \
        '#define HAVE_PERROR 1' \
        '#define HAVE_GETENV 1' \
        '#define CONFIG_ANSI_ARROWS 1' \
        '#define CONFIG_EOF 1' \
        '#define CONFIG_SIGSTOP 0' \
        '#define CONFIG_UNIQUE_HISTORY 1' \
        '#define CONFIG_TERMINAL_BELL 1' \
        '#define SYS_UNIX 1' \
        '#define PACKAGE_VERSION "1.17.1"' \
        > src/config.h
      OBJS=""
      for f in src/editline.c src/complete.c src/sysunix.c; do
        "$GENODE_CC" $GENODE_COMMON_FLAGS $GENODE_C_INC -O2 -DHAVE_CONFIG_H -Isrc -Iinclude -c "$f" -o "$f.o"
        OBJS="$OBJS $f.o"
      done
      "$GENODE_AR" rcs libeditline.a $OBJS
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/pkgconfig" "$out/include"
      cp libeditline.a "$out/lib/"
      cp include/editline.h "$out/include/"
      printf '%s\n' \
        "prefix=$out" \
        'libdir=''${prefix}/lib' \
        'includedir=''${prefix}/include' \
        'Name: libeditline' \
        'Description: Line editing library (Genode x86_64)' \
        'Version: 1.17.1' \
        'Libs: -L''${libdir} -leditline' \
        'Cflags: -I''${includedir}' \
        > "$out/lib/pkgconfig/libeditline.pc"
      runHook postInstall
    '';
  };

  # 7. libsodium (1.0.22) — portable pure C implementation compiled cleanly for Genode
  libsodium = genodeStdenv.mkGenodePackage {
    pname = "genode-libsodium";
    version = "1.0.22";
    src = pkgs.libsodium.src;

    buildPhase = ''
      runHook preBuild
      mkdir -p build/include/sodium
      cp -r src/libsodium/include/. build/include/
      sed \
        -e 's/@VERSION@/1.0.22/g' \
        -e 's/@SODIUM_LIBRARY_VERSION_MAJOR@/26/g' \
        -e 's/@SODIUM_LIBRARY_VERSION_MINOR@/2/g' \
        -e 's/@SODIUM_LIBRARY_MINIMAL_DEF@//g' \
        src/libsodium/include/sodium/version.h.in > build/include/sodium/version.h

      # Genode libc does not provide FreeBSD 12's getrandom(2); use /dev/urandom (vfs_jitterentropy)
      sed -i 's/#.*define HAVE_LINUX_COMPATIBLE_GETRANDOM//' \
        src/libsodium/randombytes/sysrandom/randombytes_sysrandom.c \
        src/libsodium/randombytes/internal/randombytes_internal_random.c

      CFLAGS="$GENODE_COMMON_FLAGS $GENODE_C_INC -O2 -DCONFIGURED=1 -DSODIUM_STATIC=1 -DHAVE_PTHREAD=1 -DHAVE_POSIX_MEMALIGN=1 -DHAVE_MMAP=1 -DHAVE_MADVISE=1 -DHAVE_MPROTECT=1 -DHAVE_RAISE=1 -DHAVE_SYS_MMAN_H=1 -DHAVE_C_VARARRAYS=1 -DHAVE_TI_MODE=1 -DNATIVE_LITTLE_ENDIAN=1 -Ibuild/include -Ibuild/include/sodium -Isrc/libsodium/include -Isrc/libsodium/include/sodium"

      # Compile portable C sources (skip x86 ASM/AVX/AESNI/ARM/WASM platform-specific dirs)
      mkdir -p build/objs
      find src/libsodium -name '*.c' \
        ! -path '*/aesni/*' \
        ! -path '*/armcrypto/*' \
        ! -path '*/avx2/*' \
        ! -path '*/avx512f/*' \
        ! -path '*/dolbeau/*' \
        ! -path '*/sandy2x/*' \
        ! -path '*/sse2/*' \
        ! -path '*/sse41/*' \
        ! -path '*/ssse3/*' \
        ! -path '*/amd64/*' \
        -print0 | xargs -0 -P "$NIX_BUILD_CORES" -I{} sh -c '
          src="$1"
          out="build/objs/$(echo "$src" | tr "/." "__").o"
          "$GENODE_CC" '"$CFLAGS"' -c "$src" -o "$out"
        ' _ {}

      "$GENODE_AR" rcs build/libsodium.a build/objs/*.o
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/pkgconfig" "$out/include"
      cp build/libsodium.a "$out/lib/"
      cp -r build/include/. "$out/include/"
      rm -f "$out/include/sodium/version.h.in"
      printf '%s\n' \
        "prefix=$out" \
        'libdir=''${prefix}/lib' \
        'includedir=''${prefix}/include' \
        'Name: libsodium' \
        'Description: NaCl crypto library (Genode x86_64)' \
        'Version: 1.0.22' \
        'Libs: -L''${libdir} -lsodium' \
        'Cflags: -I''${includedir} -DSODIUM_STATIC=1' \
        > "$out/lib/pkgconfig/libsodium.pc"
      runHook postInstall
    '';
  };

  # 8. libgit2 (1.9.7) — required by nix-fetchers
  libgit2 = genodeStdenv.mkGenodePackage {
    pname = "genode-libgit2";
    version = pkgs.libgit2.version;
    src = pkgs.libgit2.src;
    nativeBuildInputs = with pkgs; [
      cmake
      ninja
    ];

    buildPhase = ''
      runHook preBuild
      genode_write_cmake_toolchain "$TMPDIR/tc.cmake" "-isystem $GENODE_OPENSSL_API/include -isystem $GENODE_ZLIB_API/include"
      mkdir -p build && cd build
      cmake -GNinja \
        -DCMAKE_TOOLCHAIN_FILE="$TMPDIR/tc.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$out" \
        -DBUILD_SHARED_LIBS=OFF \
        -DBUILD_TESTS=OFF \
        -DBUILD_CLI=OFF \
        -DUSE_SSH=OFF \
        -DUSE_HTTPS=OpenSSL \
        -DUSE_HTTP_PARSER=builtin \
        -DUSE_BUNDLED_ZLIB=OFF \
        -DREGEX_BACKEND=builtin \
        -DUSE_NTLMCLIENT=OFF \
        -DUSE_GSSAPI=OFF \
        -DUSE_ICONV=OFF \
        -DUSE_THREADS=ON \
        -DOPENSSL_FOUND=ON \
        -DOPENSSL_INCLUDE_DIR="$GENODE_OPENSSL_API/include" \
        -DOPENSSL_CRYPTO_LIBRARY="$GENODE_OPENSSL_BIN/libcrypto-minimal.lib.so" \
        -DOPENSSL_SSL_LIBRARY="$GENODE_OPENSSL_BIN/libssl-minimal.lib.so" \
        -DOPENSSL_VERSION="1.1.1w" \
        -DZLIB_FOUND=ON \
        -DZLIB_INCLUDE_DIR="$GENODE_ZLIB_API/include" \
        -DZLIB_LIBRARY="$GENODE_ZLIB_BIN/zlib.lib.so" \
        ..
      ninja -j"$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      ninja install
      runHook postInstall
    '';
  };

  # 9. Boost 1.91.0 (headers + ONLY the 5 modules Nix 2.35 links: container, context, coroutine, iostreams, url)
  boost = genodeStdenv.mkGenodePackage {
    pname = "genode-boost";
    version = pkgs.boost.version;
    src = pkgs.boost.src;
    nativeBuildInputs = with pkgs; [
      gcc
      which
    ];

    buildPhase = ''
      runHook preBuild

      # Build host b2 tool
      patchShebangs bootstrap.sh tools/build/src/engine
      ./bootstrap.sh --with-toolset=gcc

      # Wrapper around genode-x86-g++ that strips -pthread (pthreads are built into Genode libc)
      printf '%s\n' \
        '#!${pkgs.bash}/bin/bash' \
        'args=()' \
        'for a in "$@"; do' \
        '  if [ "$a" != "-pthread" ]; then args+=("$a"); fi' \
        'done' \
        "exec \"$GENODE_CXX\" \"\''${args[@]}\"" \
        > "$TMPDIR/genode-cxx-wrap"
      chmod +x "$TMPDIR/genode-cxx-wrap"

      # Configure cross-compiler user-config.jam for genode-x86-g++
      printf '%s\n' \
        "using gcc : genode : $TMPDIR/genode-cxx-wrap : <archiver>$GENODE_AR <ranlib>$GENODE_RANLIB <cflags>\"$GENODE_COMMON_FLAGS $GENODE_C_INC -I${bzip2}/include -isystem $GENODE_ZLIB_API/include\" <cxxflags>\"$GENODE_COMMON_FLAGS $GENODE_CXX_INC -I${bzip2}/include -isystem $GENODE_ZLIB_API/include\" ;" \
        > "$TMPDIR/user-config.jam"

      ./b2 -j"$NIX_BUILD_CORES" \
        --user-config="$TMPDIR/user-config.jam" \
        --prefix="$out" \
        --layout=system \
        toolset=gcc-genode \
        target-os=freebsd \
        architecture=x86 \
        address-model=64 \
        binary-format=elf \
        abi=sysv \
        link=static \
        threading=multi \
        variant=release \
        -sNO_ZSTD=1 \
        -sNO_LZMA=1 \
        -sBZIP2_INCLUDE="${bzip2}/include" \
        -sBZIP2_LIBPATH="${bzip2}/lib" \
        -sZLIB_INCLUDE="$GENODE_ZLIB_API/include" \
        -sZLIB_LIBPATH="$GENODE_ZLIB_BIN" \
        --with-container \
        --with-context \
        --with-coroutine \
        --with-iostreams \
        --with-url \
        install

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      ls -la "$out/lib"
      runHook postInstall
    '';
  };

  # 10. pkg-config shims for Genode depot libraries (openssl-minimal, curl-minimal, libarchive, zlib, liblzma)
  #     + header-only nlohmann_json & toml11
  genodeDepotPkgConfig = genodeStdenv.mkGenodePackage {
    pname = "genode-depot-pkgconfig";
    version = "26.10.1";
    dontUnpack = true;

    buildPhase = "true";

    installPhase = ''
      runHook preInstall
      source "${genodeStdenv.genodeEnvScript}"

      LIBARCHIVE_API="$(genode_depot_dir api libarchive)"
      LIBARCHIVE_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" libarchive)"
      CURL_API="$(genode_depot_dir api curl-minimal)"
      CURL_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" curl-minimal)"
      LZMA_API="$(genode_depot_dir api liblzma)"
      LZMA_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" liblzma)"

      mkdir -p "$out/lib/pkgconfig" "$out/include"

      # Header-only nlohmann_json and toml11
      cp -r "${pkgs.nlohmann_json}/include/." "$out/include/"
      cp -r "${pkgs.toml11}/include/." "$out/include/"
      cp "${pkgs.nlohmann_json}/share/pkgconfig/nlohmann_json.pc" "$out/lib/pkgconfig/" || \
        printf '%s\n' \
          "prefix=$out" \
          'includedir=''${prefix}/include' \
          'Name: nlohmann_json' \
          'Description: JSON for Modern C++' \
          'Version: ${pkgs.nlohmann_json.version}' \
          'Cflags: -I''${includedir}' \
          > "$out/lib/pkgconfig/nlohmann_json.pc"

      printf '%s\n' \
        "prefix=$out" \
        'includedir=''${prefix}/include' \
        'Name: toml11' \
        'Description: TOML for Modern C++' \
        'Version: ${pkgs.toml11.version}' \
        'Cflags: -I''${includedir}' \
        > "$out/lib/pkgconfig/toml11.pc"

      # Genode openssl-minimal
      printf '%s\n' \
        "prefix=$GENODE_OPENSSL_API" \
        "libdir=$GENODE_OPENSSL_BIN" \
        "includedir=$GENODE_OPENSSL_API/include" \
        'Name: OpenSSL-libcrypto' \
        'Description: Genode openssl-minimal libcrypto' \
        'Version: 1.1.1w' \
        'Libs: -L''${libdir} -l:libcrypto-minimal.lib.so' \
        'Cflags: -I''${includedir} '"-I$GENODE_OPENSSL_API/include/spec/64bit" \
        > "$out/lib/pkgconfig/libcrypto.pc"

      printf '%s\n' \
        "prefix=$GENODE_OPENSSL_API" \
        "libdir=$GENODE_OPENSSL_BIN" \
        "includedir=$GENODE_OPENSSL_API/include" \
        'Name: OpenSSL-libssl' \
        'Description: Genode openssl-minimal libssl' \
        'Version: 1.1.1w' \
        'Requires: libcrypto' \
        'Libs: -L''${libdir} -l:libssl-minimal.lib.so' \
        'Cflags: -I''${includedir} '"-I$GENODE_OPENSSL_API/include/spec/64bit" \
        > "$out/lib/pkgconfig/libssl.pc"

      printf '%s\n' \
        "prefix=$GENODE_OPENSSL_API" \
        'Name: OpenSSL' \
        'Description: Genode openssl-minimal' \
        'Version: 1.1.1w' \
        'Requires: libssl libcrypto' \
        > "$out/lib/pkgconfig/openssl.pc"

      # Genode curl-minimal (8.7.1)
      printf '%s\n' \
        "prefix=$CURL_API" \
        "libdir=$CURL_BIN" \
        "includedir=$CURL_API/include" \
        'Name: libcurl' \
        'Description: Genode curl-minimal' \
        'Version: 8.7.1' \
        'Libs: -L''${libdir} -l:curl-minimal.lib.so' \
        'Cflags: -I''${includedir}' \
        > "$out/lib/pkgconfig/libcurl.pc"

      # Genode libarchive
      printf '%s\n' \
        "prefix=$LIBARCHIVE_API" \
        "libdir=$LIBARCHIVE_BIN" \
        "includedir=$LIBARCHIVE_API/include" \
        'Name: libarchive' \
        'Description: Genode libarchive' \
        'Version: 3.3.2' \
        'Libs: -L''${libdir} -l:libarchive.lib.so' \
        'Cflags: -I''${includedir}' \
        > "$out/lib/pkgconfig/libarchive.pc"

      # Genode zlib
      printf '%s\n' \
        "prefix=$GENODE_ZLIB_API" \
        "libdir=$GENODE_ZLIB_BIN" \
        "includedir=$GENODE_ZLIB_API/include" \
        'Name: zlib' \
        'Description: Genode zlib' \
        'Version: 1.3.2' \
        'Libs: -L''${libdir} -l:zlib.lib.so' \
        'Cflags: -I''${includedir}' \
        > "$out/lib/pkgconfig/zlib.pc"

      # Genode liblzma
      printf '%s\n' \
        "prefix=$LZMA_API" \
        "libdir=$LZMA_BIN" \
        "includedir=$LZMA_API/include" \
        'Name: liblzma' \
        'Description: Genode liblzma' \
        'Version: 5.2.3' \
        'Libs: -L''${libdir} -l:liblzma.lib.so' \
        'Cflags: -I''${includedir}' \
        > "$out/lib/pkgconfig/liblzma.pc"

      runHook postInstall
    '';
  };

  sysroot = pkgs.symlinkJoin {
    name = "nix-genode-sysroot-2.35";
    paths = [
      libblake3
      brotli
      zstd
      bzip2
      sqlite
      editline
      libsodium
      libgit2
      boost
      genodeDepotPkgConfig
    ];
  };
in
sysroot
// {
  inherit
    libblake3
    brotli
    zstd
    bzip2
    sqlite
    editline
    libsodium
    libgit2
    boost
    genodeDepotPkgConfig
    sysroot
    ;
}
