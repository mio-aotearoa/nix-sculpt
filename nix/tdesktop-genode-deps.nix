# Modular cross-compiled C/C++ sysroot & Genode FFI shims for upstream Telegram Desktop 7.5.3
#
# Every upstream C/C++ library is built 100% from source (`pkgs.*.src`) via
# `genodeStdenv.mkGenodePackage` for `x86_64-genode` (ZERO Linux kernel, ZERO libc.so.6).
# Clean standalone C/C++ shims provide the 6 optional Rust FFI surfaces (`tlottie`,
# `tinyasr`, `tinylid`, `tmath`, `tmarkdown`, `wallet_engine`) against the exact upstream headers.
{
  pkgs,
  genodeStdenv,
  qt6SvgGenode,
  nixGenodeDeps,
}:

let
  # 1. LZ4 (1.11.1)
  lz4 = genodeStdenv.mkGenodePackage {
    pname = "genode-lz4";
    version = pkgs.lz4.version;
    src = pkgs.lz4.src;

    buildPhase = ''
      runHook preBuild
      mkdir -p build
      # shellcheck disable=SC2206
      CFLAGS=(-O2 -ffunction-sections -fdata-sections -Ilib $GENODE_COMMON_FLAGS $GENODE_C_INC)
      for src in lib/lz4.c lib/lz4hc.c lib/lz4frame.c lib/xxhash.c; do
        obj="build/$(basename "$src" .c).o"
        "$GENODE_CC" "''${CFLAGS[@]}" -c "$src" -o "$obj"
      done
      "$GENODE_AR" rcs build/liblz4.a build/*.o
      "$GENODE_RANLIB" build/liblz4.a
      runHook postBuild
    '';

    installPhase = ''
            runHook preInstall
            mkdir -p "$out/lib/pkgconfig" "$out/include"
            cp build/liblz4.a "$out/lib/liblz4.a"
            cp lib/lz4.h lib/lz4hc.h lib/lz4frame.h lib/lz4frame_static.h "$out/include/"
            cat > "$out/lib/pkgconfig/liblz4.pc" <<EOF
      prefix=$out
      libdir=\''${prefix}/lib
      includedir=\''${prefix}/include
      Name: lz4
      Description: extremely fast lossless compression algorithm library
      Version: ${pkgs.lz4.version}
      Libs: -L\''${libdir} -llz4
      Cflags: -I\''${includedir}
      EOF
            runHook postInstall
    '';
  };

  # 2. xxHash (0.8.4)
  xxhash = genodeStdenv.mkGenodePackage {
    pname = "genode-xxhash";
    version = pkgs.xxhash.version;
    src = pkgs.xxhash.src;

    buildPhase = ''
      runHook preBuild
      mkdir -p build
      # shellcheck disable=SC2206
      "$GENODE_CC" -O2 -ffunction-sections -fdata-sections -I. $GENODE_COMMON_FLAGS $GENODE_C_INC -c xxhash.c -o build/xxhash.o
      "$GENODE_AR" rcs build/libxxhash.a build/xxhash.o
      "$GENODE_RANLIB" build/libxxhash.a
      runHook postBuild
    '';

    installPhase = ''
            runHook preInstall
            mkdir -p "$out/lib/pkgconfig" "$out/include"
            cp build/libxxhash.a "$out/lib/libxxhash.a"
            cp xxhash.h xxh3.h "$out/include/"
            cat > "$out/lib/pkgconfig/libxxhash.pc" <<EOF
      prefix=$out
      libdir=\''${prefix}/lib
      includedir=\''${prefix}/include
      Name: xxhash
      Description: extremely fast hash algorithm
      Version: ${pkgs.xxhash.version}
      Libs: -L\''${libdir} -lxxhash
      Cflags: -I\''${includedir}
      EOF
            runHook postInstall
    '';
  };

  # 3. minizip-ng (compat mode, backed by Genode zlib)
  minizip = genodeStdenv.mkGenodePackage {
    pname = "genode-minizip";
    version = pkgs.minizip-ng-compat.version;
    src = pkgs.minizip-ng-compat.src;

    nativeBuildInputs = with pkgs; [
      cmake
      ninja
    ];

    buildPhase = ''
      runHook preBuild
      genode_write_cmake_toolchain "$PWD/genode-toolchain.cmake" "-O2 -isystem $GENODE_ZLIB_API/include" "-O2 -isystem $GENODE_ZLIB_API/include"

      cmake -S . -B build -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$PWD/genode-toolchain.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$out" \
        -DBUILD_SHARED_LIBS=OFF \
        -DMZ_COMPAT=ON \
        -DMZ_ZLIB=ON \
        -DMZ_BZIP2=OFF \
        -DMZ_LZMA=OFF \
        -DMZ_ZSTD=OFF \
        -DMZ_PPMD=OFF \
        -DMZ_OPENSSL=OFF \
        -DMZ_PKCRYPT=OFF \
        -DMZ_WZAES=OFF \
        -DMZ_SIGNING=OFF \
        -DMZ_ICONV=OFF \
        -DMZ_FETCH_LIBS=OFF \
        -DZLIB_INCLUDE_DIR="$GENODE_ZLIB_API/include" \
        -DZLIB_LIBRARY="$GENODE_ZLIB_BIN/zlib.lib.so"

      cmake --build build -j "$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      cmake --install build
      runHook postInstall
    '';
  };

  # 4. libopus (1.6.1)
  opus = genodeStdenv.mkGenodePackage {
    pname = "genode-opus";
    version = pkgs.libopus.version;
    src = pkgs.libopus.src;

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
        -DCMAKE_INSTALL_PREFIX="$out" \
        -DBUILD_SHARED_LIBS=OFF \
        -DOPUS_BUILD_TESTING=OFF \
        -DOPUS_BUILD_PROGRAMS=OFF \
        -DOPUS_INSTALL_PKG_CONFIG_MODULE=ON

      cmake --build build -j "$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      cmake --install build
      runHook postInstall
    '';
  };

  # 5. qrcodegen C++ (1.8.0)
  qrcodegen = genodeStdenv.mkGenodePackage {
    pname = "genode-qrcodegen";
    version = pkgs.qrcodegen.version;
    src = pkgs.qrcodegen.src;

    buildPhase = ''
      runHook preBuild
      mkdir -p build
      # shellcheck disable=SC2206
      "$GENODE_CXX" -std=c++17 -O2 -ffunction-sections -fdata-sections -Icpp $GENODE_COMMON_FLAGS $GENODE_CXX_INC -c cpp/qrcodegen.cpp -o build/qrcodegen.o
      "$GENODE_AR" rcs build/libqrcodegencpp.a build/qrcodegen.o
      "$GENODE_RANLIB" build/libqrcodegencpp.a
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib" "$out/include/qrcodegen"
      cp build/libqrcodegencpp.a "$out/lib/libqrcodegencpp.a"
      cp cpp/qrcodegen.hpp "$out/include/qrcodegen/qrcodegen.hpp"
      cp cpp/qrcodegen.hpp "$out/include/qrcodegen/QrCode.hpp"
      runHook postInstall
    '';
  };

  # 6. tde2e (from upstream TDLib with TD_E2E_ONLY=ON + patches/tdlib-genode.patch)
  tde2e = genodeStdenv.mkGenodePackage {
    pname = "genode-tde2e";
    version = pkgs.tdlib.version;
    src = pkgs.tdlib.src;
    patches = [ ../patches/tdlib-genode.patch ];

    nativeBuildInputs = with pkgs; [
      cmake
      ninja
      gperf
      gcc
      php
    ];

    buildPhase = ''
            runHook preBuild

            # Phase 1: Host codegen for tdutils MIME tables (mime_type_to_extension.cpp)
            cmake -S . -B build-host -G Ninja \
              -DCMAKE_BUILD_TYPE=Release \
              -DTD_E2E_ONLY=ON \
              -DOPENSSL_ROOT_DIR="${pkgs.openssl.dev}" \
              -DOPENSSL_CRYPTO_LIBRARY="${pkgs.openssl.out}/lib/libcrypto.so" \
              -DOPENSSL_SSL_LIBRARY="${pkgs.openssl.out}/lib/libssl.so" \
              -DZLIB_INCLUDE_DIR="${pkgs.zlib.dev}/include" \
              -DZLIB_LIBRARY="${pkgs.zlib.out}/lib/libz.so"
            cmake --build build-host --target prepare_cross_compiling -j "$NIX_BUILD_CORES"

            # Phase 2: Cross-compile tde2e + tdutils for Genode x86_64
            genode_write_cmake_toolchain "$PWD/genode-toolchain.cmake" \
              "-O2 -isystem $GENODE_OPENSSL_API/include -isystem $GENODE_ZLIB_API/include" \
              "-O2 -isystem $GENODE_OPENSSL_API/include -isystem $GENODE_ZLIB_API/include"

            cat >> "$PWD/genode-toolchain.cmake" <<'EOF'
      set(HAVE_STD_ATOMIC_LOCK_FREE 1 CACHE BOOL "" FORCE)
      set(CMAKE_CROSSCOMPILING TRUE)
      set(TD_NO_NATIVE_POLL OFF)
      EOF

            cmake -S . -B build -G Ninja \
              -DCMAKE_TOOLCHAIN_FILE="$PWD/genode-toolchain.cmake" \
              -DCMAKE_BUILD_TYPE=Release \
              -DCMAKE_INSTALL_PREFIX="$out" \
              -DTD_E2E_ONLY=ON \
              -DOPENSSL_INCLUDE_DIR="$GENODE_OPENSSL_API/include" \
              -DOPENSSL_CRYPTO_LIBRARY="$GENODE_OPENSSL_BIN/libcrypto-minimal.lib.so" \
              -DOPENSSL_SSL_LIBRARY="$GENODE_OPENSSL_BIN/libssl-minimal.lib.so" \
              -DZLIB_INCLUDE_DIR="$GENODE_ZLIB_API/include" \
              -DZLIB_LIBRARY="$GENODE_ZLIB_BIN/zlib.lib.so"

            cmake --build build -j "$NIX_BUILD_CORES"
            runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      cmake --install build
      runHook postInstall
    '';
  };

  # 7. OpenAL Soft (1.24.3, static library with null/loopback/wave backends for Genode)
  openal = genodeStdenv.mkGenodePackage {
    pname = "genode-openal-soft";
    version = pkgs.openal-soft.version;
    src = pkgs.openal-soft.src;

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
        -DCMAKE_INSTALL_PREFIX="$out" \
        -DLIBTYPE=STATIC \
        -DALSOFT_UTILS=OFF \
        -DALSOFT_NO_CONFIG_UTIL=ON \
        -DALSOFT_EXAMPLES=OFF \
        -DALSOFT_TESTS=OFF \
        -DALSOFT_INSTALL_EXAMPLES=OFF \
        -DALSOFT_INSTALL_UTILS=OFF \
        -DALSOFT_BACKEND_ALSA=OFF \
        -DALSOFT_BACKEND_OSS=OFF \
        -DALSOFT_BACKEND_PULSEAUDIO=OFF \
        -DALSOFT_BACKEND_PIPEWIRE=OFF \
        -DALSOFT_BACKEND_JACK=OFF \
        -DALSOFT_BACKEND_PORTAUDIO=OFF \
        -DALSOFT_BACKEND_SDL2=OFF \
        -DALSOFT_BACKEND_SDL3=OFF \
        -DALSOFT_BACKEND_SNDIO=OFF \
        -DALSOFT_BACKEND_SOLARIS=OFF \
        -DALSOFT_BACKEND_OTHERIO=OFF \
        -DALSOFT_BACKEND_WAVE=ON \
        -DALSOFT_REQUIRE_ALSA=OFF

      cmake --build build -j "$NIX_BUILD_CORES"
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      cmake --install build
      runHook postInstall
    '';
  };

  # 8. FFmpeg (libavutil, libavcodec, libavformat, libavfilter, libswscale, libswresample)
  ffmpeg = genodeStdenv.mkGenodePackage {
    pname = "genode-ffmpeg";
    version = pkgs.ffmpeg-headless.version;
    src = pkgs.ffmpeg-headless.src;

    nativeBuildInputs = with pkgs; [
      nasm
      perl
      pkg-config
      gnumake
    ];

    buildPhase = ''
            runHook preBuild

            genode_populate_lib_dir "$TMPDIR/libs"
            ln -sf "$GENODE_ZLIB_BIN/zlib.lib.so" "$TMPDIR/libs/libz.so"
            ln -sf "$GENODE_LIBC_BIN/libm.lib.so" "$TMPDIR/libs/libm.so"
            ln -sf "$GENODE_LIBC_BIN/libc.lib.so" "$TMPDIR/libs/libc.so"
            ln -sf "$GENODE_LIBC_BIN/libc.lib.so" "$TMPDIR/libs/libpthread.so"

            # Wrapper around genode-x86-gcc that supplies Genode libc headers for compilation
            # and native Genode ld.lib.so link flags for FFmpeg configure link tests.
            cat > "$TMPDIR/genode-cc-wrap" <<EOF
      #!${pkgs.bash}/bin/bash
      compile_only=0
      for a in "\$@"; do
        case "\$a" in
          -c|-S|-E|-M|-MM) compile_only=1 ;;
        esac
      done
      if [ "\$compile_only" -eq 1 ]; then
        exec "$GENODE_CC" $GENODE_COMMON_FLAGS $GENODE_C_INC -isystem "$GENODE_ZLIB_API/include" -isystem "${opus}/include" -isystem "${opus}/include/opus" "\$@"
      else
        exec "$GENODE_CC" $GENODE_COMMON_FLAGS $GENODE_C_INC -isystem "$GENODE_ZLIB_API/include" -isystem "${opus}/include" -isystem "${opus}/include/opus" \
          -nostdlib -Wl,--allow-shlib-undefined -Wl,--dynamic-linker=ld.lib.so -Wl,-rpath-link="$TMPDIR/libs" \
          -L"$TMPDIR/libs" -L"${opus}/lib" "\$@" \
          -Wl,--start-group -l:zlib.lib.so -l:libc.lib.so -l:libm.lib.so -l:ld.lib.so "$GENODE_LIBGCC" -Wl,--end-group
      fi
      EOF
            chmod +x "$TMPDIR/genode-cc-wrap"

            PKG_CONFIG_PATH="${opus}/lib/pkgconfig" \
            ./configure \
              --prefix="$out" \
              --enable-cross-compile \
              --arch=x86_64 \
              --target-os=freebsd \
              --cc="$TMPDIR/genode-cc-wrap" \
              --ar="$GENODE_AR" \
              --ranlib="$GENODE_RANLIB" \
              --strip="$GENODE_STRIP" \
              --enable-static \
              --disable-shared \
              --disable-programs \
              --disable-doc \
              --disable-debug \
              --disable-network \
              --disable-autodetect \
              --disable-xlib \
              --disable-vaapi \
              --disable-vdpau \
              --disable-vulkan \
              --disable-alsa \
              --disable-sndio \
              --disable-bzlib \
              --disable-lzma \
              --disable-iconv \
              --enable-zlib \
              --enable-libopus \
              --enable-pic \
              --extra-libs="-lopus"

            make -j "$NIX_BUILD_CORES"
            runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      make install
      runHook postInstall
    '';
  };

  # 9. Clean standalone Genode C/C++ shims for optional Rust FFI libraries + rnnoise
  rustFfiShims = genodeStdenv.mkGenodePackage {
    pname = "genode-tdesktop-ffi-shims";
    version = "7.5.3";
    dontUnpack = true;

    nativeBuildInputs = [ pkgs.python3 ];

    buildPhase = ''
            runHook preBuild
            mkdir -p build/include/tlottie build/include/tinyasr build/include/tinylid build/include/tmath build/include/tmarkdown build/include/wallet_engine

            # Consume upstream FFI headers directly from nixpkgs (zero duplication!)
            cp -r "${pkgs.tlottie}/include/." build/include/tlottie/
            if [ -d build/include/tlottie/tlottie ]; then
              cp -r build/include/tlottie/tlottie/* build/include/tlottie/
            fi
            cp -r "${pkgs.tinyasr}/include/tinyasr/." build/include/tinyasr/
            cp -r "${pkgs.tinylid}/include/tinylid/." build/include/tinylid/
            cp -r "${pkgs.tmath}/include/tmath/." build/include/tmath/
            cp -r "${pkgs.tmarkdown}/include/tmarkdown/." build/include/tmarkdown/
            cp -r "${pkgs.wallet-engine}/include/wallet_engine/." build/include/wallet_engine/
            cp "${pkgs.rnnoise.src}/include/rnnoise.h" build/include/rnnoise.h

            # Compile tlottie/tinyasr/tinylid/tmath/tmarkdown C shims
            # shellcheck disable=SC2206
            "$GENODE_CC" -std=c11 -O2 -ffunction-sections -fdata-sections \
              -Ibuild/include \
              $GENODE_COMMON_FLAGS $GENODE_C_INC \
              -c "${./tdesktop/shims/rust_ffi_shims.c}" -o build/rust_ffi_shims.o

            for lib in libtlottie.a libtinyasr.a libtinylid.a libtmath_c.a libtmarkdown_c.a; do
              "$GENODE_AR" rcs "build/$lib" build/rust_ffi_shims.o
              "$GENODE_RANLIB" "build/$lib"
            done

            # Minimal rnnoise C shim (noise suppression pass-through when calls are disabled)
            cat > build/rnnoise_shim.c <<'EOF'
      #include <rnnoise.h>
      #include <stdlib.h>
      #include <string.h>
      int rnnoise_get_size(void) { return 16; }
      int rnnoise_get_frame_size(void) { return 480; }
      int rnnoise_init(DenoiseState *st, RNNModel *model) { (void)st; (void)model; return 0; }
      DenoiseState *rnnoise_create(RNNModel *model) { (void)model; return (DenoiseState *)calloc(1, 16); }
      void rnnoise_destroy(DenoiseState *st) { free(st); }
      float rnnoise_process_frame(DenoiseState *st, float *out, const float *in) {
        (void)st;
        if (out && in && out != in) memcpy(out, in, 480 * sizeof(float));
        return 0.0f;
      }
      RNNModel *rnnoise_model_from_buffer(const void *data, int len) { (void)data; (void)len; return NULL; }
      RNNModel *rnnoise_model_from_file(FILE *f) { (void)f; return NULL; }
      RNNModel *rnnoise_model_from_filename(const char *filename) { (void)filename; return NULL; }
      void rnnoise_model_free(RNNModel *model) { (void)model; }
      EOF
            # shellcheck disable=SC2206
            "$GENODE_CC" -std=c11 -O2 -Ibuild/include $GENODE_COMMON_FLAGS $GENODE_C_INC -c build/rnnoise_shim.c -o build/rnnoise_shim.o
            "$GENODE_AR" rcs build/librnnoise.a build/rnnoise_shim.o
            "$GENODE_RANLIB" build/librnnoise.a

            # Auto-generate wallet_engine UniFFI scaffolding C++ stubs directly from upstream header
            python3 "${./tdesktop/shims/gen_wallet_stubs.py}" \
              build/include/wallet_engine/wallet_engine_scaffolding.hpp \
              build/include/wallet_engine/wallet_engine.cpp \
              build/wallet_engine_stubs.cpp

            # shellcheck disable=SC2206
            "$GENODE_CXX" -std=c++20 -O2 -ffunction-sections -fdata-sections \
              -Ibuild/include \
              $GENODE_COMMON_FLAGS $GENODE_CXX_INC \
              -c build/wallet_engine_stubs.cpp -o build/wallet_engine_stubs.o
            "$GENODE_AR" rcs build/libwallet_engine.a build/wallet_engine_stubs.o
            "$GENODE_RANLIB" build/libwallet_engine.a

            runHook postBuild
    '';

    installPhase = ''
            runHook preInstall
            mkdir -p "$out/lib/pkgconfig" "$out/include"
            cp build/lib*.a "$out/lib/"
            cp -r build/include/. "$out/include/"
            cat > "$out/lib/pkgconfig/rnnoise.pc" <<EOF
      prefix=$out
      libdir=\''${prefix}/lib
      includedir=\''${prefix}/include
      Name: rnnoise
      Description: RNNoise Genode shim
      Version: 0.2
      Libs: -L\''${libdir} -lrnnoise
      Cflags: -I\''${includedir}
      EOF
            runHook postInstall
    '';
  };

  # 10. Unified cross-compiled sysroot for upstream Telegram Desktop 7.5.3
  sysroot = pkgs.symlinkJoin {
    name = "tdesktop-genode-sysroot-7.5.3";
    paths = [
      qt6SvgGenode
      lz4
      xxhash
      minizip
      opus
      qrcodegen
      tde2e
      openal
      ffmpeg
      rustFfiShims
      nixGenodeDeps.boost
      pkgs.range-v3
      pkgs.tl-expected
      pkgs.microsoft-gsl
    ];
  };
in
{
  inherit
    lz4
    xxhash
    minizip
    opus
    qrcodegen
    tde2e
    openal
    ffmpeg
    rustFfiShims
    sysroot
    ;
}
