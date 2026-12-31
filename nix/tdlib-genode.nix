# Cross-compile official Telegram TDLib (1.8.72) 100% from source for Genode / Sculpt OS x86_64
#
# Zero Linux kernel, zero VM: compiles TDLib directly against Genode's FreeBSD-based
# `libc`, `stdcxx`, `openssl-minimal`, and `zlib` using POSIX `poll()` (`TD_POLL_POLL`)
# and Genode `vfs_pipe` (`pipe()`) for EventFd wakeup.
{
  pkgs,
  genodeToolchain,
  sculptDepot,
  arch ? "x86_64",
}:

let
  toolArch = if arch == "x86_64" then "x86" else arch;
  tdSrc = pkgs.tdlib.src;
  tdVersion = pkgs.tdlib.version;

  # Stage 1: Generate TL C++ sources and MIME tables on the build host.
  tdlibGenerated = pkgs.stdenv.mkDerivation {
    pname = "tdlib-genode-generated";
    version = tdVersion;
    src = tdSrc;

    nativeBuildInputs = with pkgs; [
      cmake
      gperf
      ninja
    ];

    dontConfigure = true;

    buildPhase = ''
      runHook preBuild
      mkdir -p build
      cd build
      cmake -GNinja \
        -DTD_GENERATE_SOURCE_FILES=ON \
        -DTD_ENABLE_JNI=OFF \
        -DTD_ENABLE_DOTNET=OFF \
        ..
      ninja -j"$NIX_BUILD_CORES" prepare_cross_compiling
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/td/generate" "$out/tdutils/generate"
      cp -r ../td/generate/auto "$out/td/generate/"
      cp -r ../tdutils/generate/auto "$out/tdutils/generate/"
      runHook postInstall
    '';
  };

  genodePortPatch = ../scripts/patch-tdlib-genode.py;
in
pkgs.stdenv.mkDerivation {
  pname = "tdlib-genode-${arch}";
  version = tdVersion;
  src = tdSrc;

  nativeBuildInputs = with pkgs; [
    cmake
    genodeToolchain
    gperf
    ninja
    python3
  ];

  hardeningDisable = [ "all" ];
  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    # Copy pre-generated TL/MIME sources from Stage 1
    cp -r "${tdlibGenerated}/td/generate/auto" td/generate/
    cp -r "${tdlibGenerated}/tdutils/generate/auto" tdutils/generate/
    chmod -R u+w td/generate/auto tdutils/generate/auto

    # Apply Genode portability patch
    python3 "${genodePortPatch}"

    # Locate Genode depot API include & binary directories
    DEPOT="${sculptDepot}/depot/genodelabs"
    LIBC_API="$(find "$DEPOT/api/libc" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    STDCXX_API="$(find "$DEPOT/api/stdcxx" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    OPENSSL_API="$(find "$DEPOT/api/openssl-minimal" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    OPENSSL_BIN="$(find "$DEPOT/bin/${arch}/openssl-minimal" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    ZLIB_API="$(find "$DEPOT/api/zlib" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    ZLIB_BIN="$(find "$DEPOT/bin/${arch}/zlib" -mindepth 1 -maxdepth 1 -type d | head -n1)"

    CC_BIN="${genodeToolchain}/bin/genode-${toolArch}-gcc"
    CXX_BIN="${genodeToolchain}/bin/genode-${toolArch}-g++"
    AR_BIN="${genodeToolchain}/bin/genode-${toolArch}-ar"
    RANLIB_BIN="${genodeToolchain}/bin/genode-${toolArch}-ranlib"
    GCC_INC="$("$CXX_BIN" -print-file-name=include)"
    GCC_INC_FIXED="$("$CXX_BIN" -print-file-name=include-fixed)"

    GENODE_COMMON_FLAGS="-m64 -fPIC -D__FreeBSD__=12 -D__GENODE__ -nostdinc"
    GENODE_COMMON_FLAGS="$GENODE_COMMON_FLAGS -fno-builtin-sin -fno-builtin-cos -fno-builtin-sinf -fno-builtin-cosf"

    GENODE_C_INC="-isystem $OPENSSL_API/include/spec/64bit -isystem $LIBC_API/include/libc -isystem $LIBC_API/include/spec/${arch}/libc -isystem $LIBC_API/include/spec/x86/libc -isystem $LIBC_API/include/libc-genode -isystem $GCC_INC -isystem $GCC_INC_FIXED"
    GENODE_CXX_INC="-isystem $STDCXX_API/include/stdcxx -isystem $STDCXX_API/include/stdcxx/std -isystem $STDCXX_API/include/stdcxx/c_global -isystem $STDCXX_API/include/spec/${arch}/stdcxx $GENODE_C_INC"

    printf '%s\n' \
      'set(CMAKE_SYSTEM_NAME Generic)' \
      'set(CMAKE_SYSTEM_PROCESSOR ${arch})' \
      'set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)' \
      "set(CMAKE_C_COMPILER \"$CC_BIN\")" \
      "set(CMAKE_CXX_COMPILER \"$CXX_BIN\")" \
      "set(CMAKE_AR \"$AR_BIN\")" \
      "set(CMAKE_RANLIB \"$RANLIB_BIN\")" \
      "set(CMAKE_C_FLAGS_INIT \"$GENODE_COMMON_FLAGS $GENODE_C_INC -DSQLITE_OS_UNIX=1 -DSQLITE_OMIT_LOAD_EXTENSION=1\")" \
      "set(CMAKE_CXX_FLAGS_INIT \"$GENODE_COMMON_FLAGS $GENODE_CXX_INC\")" \
      'set(THREADS_PREFER_PTHREAD_FLAG OFF)' \
      'set(CMAKE_THREAD_LIBS_INIT "")' \
      'set(CMAKE_HAVE_THREADS_LIBRARY 1)' \
      'set(CMAKE_USE_WIN32_THREADS_INIT 0)' \
      'set(CMAKE_USE_PTHREADS_INIT 1)' \
      'set(THREADS_HAVE_PTHREAD_ARG OFF)' \
      > "$TMPDIR/genode-toolchain.cmake"

    mkdir -p build-genode
    cd build-genode

    cmake -GNinja \
      -DCMAKE_TOOLCHAIN_FILE="$TMPDIR/genode-toolchain.cmake" \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX="$out" \
      -DTD_ENABLE_JNI=OFF \
      -DTD_ENABLE_DOTNET=OFF \
      -DTD_INSTALL_SHARED_LIBRARIES=OFF \
      -DTD_INSTALL_STATIC_LIBRARIES=ON \
      -DBUILD_TESTING=OFF \
      -DOPENSSL_FOUND=ON \
      -DOPENSSL_INCLUDE_DIR="$OPENSSL_API/include" \
      -DOPENSSL_CRYPTO_LIBRARY="$OPENSSL_BIN/libcrypto-minimal.lib.so" \
      -DOPENSSL_SSL_LIBRARY="$OPENSSL_BIN/libssl-minimal.lib.so" \
      -DOPENSSL_LIBRARIES="$OPENSSL_BIN/libssl-minimal.lib.so;$OPENSSL_BIN/libcrypto-minimal.lib.so" \
      -DOPENSSL_VERSION="1.1.1w" \
      -DZLIB_FOUND=ON \
      -DZLIB_INCLUDE_DIR="$ZLIB_API/include" \
      -DZLIB_LIBRARY="$ZLIB_BIN/zlib.lib.so" \
      -DZLIB_LIBRARIES="$ZLIB_BIN/zlib.lib.so" \
      ..

    ninja -j"$NIX_BUILD_CORES" tdjson_static

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib" "$out/include/td/telegram"
    # Install all static TDLib archives needed to link a Genode app
    find . -name 'libtd*.a' -exec cp -v {} "$out/lib/" \;
    cp ../td/telegram/td_json_client.h "$out/include/td/telegram/"
    cp ../td/telegram/td_log.h "$out/include/td/telegram/"
    cp td/telegram/tdjson_export.h "$out/include/td/telegram/"

    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Official Telegram TDLib ${tdVersion} cross-compiled from source for Genode / Sculpt OS (${arch}, no Linux kernel)";
    homepage = "https://core.telegram.org/tdlib";
    license = licenses.boost;
    platforms = [ "x86_64-linux" ];
  };
}
