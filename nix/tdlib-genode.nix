# Cross-compile official Telegram TDLib (1.8.72) 100% from source for Genode / Sculpt OS x86_64
#
# Zero Linux kernel, zero VM: compiles TDLib directly against Genode's FreeBSD-based
# `libc`, `stdcxx`, `openssl-minimal`, and `zlib` using POSIX `poll()` (`TD_POLL_POLL`)
# and Genode `vfs_pipe` (`pipe()`) for EventFd wakeup via `genodeStdenv.mkGenodePackage`.
{
  pkgs,
  genodeStdenv,
}:

let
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
in
genodeStdenv.mkGenodePackage {
  pname = "tdlib-genode-${genodeStdenv.arch}";
  version = tdVersion;
  src = tdSrc;
  patches = [ ../patches/tdlib-genode.patch ];

  nativeBuildInputs = with pkgs; [
    cmake
    gperf
    ninja
  ];

  buildPhase = ''
    runHook preBuild

    # Copy pre-generated TL/MIME sources from Stage 1
    cp -r "${tdlibGenerated}/td/generate/auto" td/generate/
    cp -r "${tdlibGenerated}/tdutils/generate/auto" tdutils/generate/
    chmod -R u+w td/generate/auto tdutils/generate/auto

    genode_write_cmake_toolchain \
      "$TMPDIR/genode-toolchain.cmake" \
      "-DSQLITE_OS_UNIX=1 -DSQLITE_OMIT_LOAD_EXTENSION=1" \
      ""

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
      -DOPENSSL_INCLUDE_DIR="$GENODE_OPENSSL_API/include" \
      -DOPENSSL_CRYPTO_LIBRARY="$GENODE_OPENSSL_BIN/libcrypto-minimal.lib.so" \
      -DOPENSSL_SSL_LIBRARY="$GENODE_OPENSSL_BIN/libssl-minimal.lib.so" \
      -DOPENSSL_LIBRARIES="$GENODE_OPENSSL_BIN/libssl-minimal.lib.so;$GENODE_OPENSSL_BIN/libcrypto-minimal.lib.so" \
      -DOPENSSL_VERSION="1.1.1w" \
      -DZLIB_FOUND=ON \
      -DZLIB_INCLUDE_DIR="$GENODE_ZLIB_API/include" \
      -DZLIB_LIBRARY="$GENODE_ZLIB_BIN/zlib.lib.so" \
      -DZLIB_LIBRARIES="$GENODE_ZLIB_BIN/zlib.lib.so" \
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
    description = "Official Telegram TDLib cross-compiled from source for Genode / Sculpt OS (zero Linux kernel)";
    homepage = "https://core.telegram.org/tdlib";
    license = licenses.boost;
    platforms = [ "x86_64-linux" ];
  };
}
