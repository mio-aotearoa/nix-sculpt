# Native Sculpt OS 26.10.1 Port of Upstream Telegram Desktop 7.5.3 (`tdesktop`)
#
# Cross-compiles real upstream `pkgs.telegram-desktop.unwrapped.src` (v7.5.3) natively
# for `x86_64-genode` (`ld.lib.so`, Qt 6.8.3 + Qt6Svg, FFmpeg, OpenAL, Opus, LZ4,
# xxHash, minizip, Boost, tde2e, OpenSSL, zlib, libjpeg) with a standalone Genode/Sculpt
# platform backend (`nix/tdesktop/platform/`) and minimal semantic CMake patch
# (`patches/tdesktop-genode.patch`).
#
# Runs directly on Genode's `base-hw` microkernel — ZERO Linux kernel, ZERO VM.
{
  pkgs,
  genodeStdenv,
  qt6SvgGenode,
  tdesktopHostCodegen,
  tdesktopGenodeDeps,
  depotUser ? "nixsculpt",
}:

let
  inherit (genodeStdenv) hid;
  tdVersion = pkgs.telegram-desktop.unwrapped.version;
  sysroot = tdesktopGenodeDeps.sysroot;

  telegramBinary = genodeStdenv.mkGenodePackage {
    pname = "telegram-desktop-genode-bin";
    version = tdVersion;
    src = pkgs.telegram-desktop.unwrapped.src;
    patches = [
      ../patches/tdesktop-genode.patch
      ../patches/tdesktop-genode-delayed-activation.patch
      ../patches/tdesktop-genode-screen-reader.patch
      ../patches/tdesktop-genode-calls.patch
    ];
    dontWrapQtApps = true;

    nativeBuildInputs = with pkgs; [
      cmake
      gcc
      ninja
      python3
      pkg-config
      qt6.qtshadertools
    ];

    buildPhase = ''
            runHook preBuild

            mkdir -p build/host-tools
            genode_populate_lib_dir build/libs

            # Build the 2 tiny zero-dependency zxcvbn host generators with host g++
            g++ -std=c++17 -O2 -w Telegram/ThirdParty/zxcvbn/dict-generate.cpp -o build/host-tools/zxcvbn_dictgen
            g++ -std=c++20 -O2 -ITelegram/SourceFiles \
              Telegram/SourceFiles/_other/zxcvbn_translit.cpp \
              Telegram/SourceFiles/ui/passcode_strength_translit.cpp \
              -o build/host-tools/zxcvbn_translit

            GENODE_JPEG_API="$(genode_depot_dir api jpeg)"
            GENODE_JPEG_BIN="$(genode_depot_dir "bin/$GENODE_ARCH" jpeg)"
            GENODE_ICONV_API="$(genode_depot_dir api libiconv)"
            GENODE_ICONV_BIN="$(genode_depot_dir "bin/$GENODE_ARCH" libiconv)"
            GENODE_MESA_API="$(genode_depot_dir api mesa-minimal)"
            GENODE_ZLIB_API="$(genode_depot_dir api zlib)"
            GENODE_ZLIB_BIN="$(genode_depot_dir "bin/$GENODE_ARCH" zlib)"
            ln -sf "$GENODE_JPEG_BIN/jpeg.lib.so" build/libs/jpeg.lib.so
            ln -sf "$GENODE_ICONV_BIN/libiconv.lib.so" build/libs/libiconv.lib.so
            ln -sf "$GENODE_QT6_BIN/libQt6OpenGL.lib.so" build/libs/libQt6OpenGL.lib.so
            ln -sf "$GENODE_QT6_BIN/libQt6OpenGLWidgets.lib.so" build/libs/libQt6OpenGLWidgets.lib.so
            ln -sf "$GENODE_ZLIB_BIN/zlib.lib.so" build/libs/libz.so
            ar rcs build/libs/libpthread.a
            ar rcs build/libs/libdl.a
            ar rcs build/libs/libatomic.a

            # Write CMake toolchain for Genode x86_64 with full native ld.lib.so link flags
            cat > "$PWD/genode-tdesktop-toolchain.cmake" <<EOF
      set(CMAKE_SYSTEM_NAME Generic)
      set(CMAKE_SYSTEM_PROCESSOR x86_64)
      set(GENODE TRUE CACHE BOOL "" FORCE)
      set(LINUX FALSE CACHE BOOL "" FORCE)
      set(UNIX TRUE CACHE BOOL "" FORCE)
      set(CMAKE_CROSSCOMPILING TRUE)
      set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)

      set(CMAKE_C_COMPILER "$GENODE_CC")
      set(CMAKE_CXX_COMPILER "$GENODE_CXX")
      set(CMAKE_AR "$GENODE_AR")
      set(CMAKE_RANLIB "$GENODE_RANLIB")
      set(CMAKE_C_FLAGS_INIT "$GENODE_COMMON_FLAGS $GENODE_C_INC -isystem $GENODE_OPENSSL_API/include -isystem $GENODE_ZLIB_API/include -isystem $GENODE_JPEG_API/include -isystem $GENODE_ICONV_API/include -isystem $GENODE_MESA_API/include -isystem ${sysroot}/include -O2")
      set(CMAKE_CXX_FLAGS_INIT "$GENODE_COMMON_FLAGS $GENODE_CXX_INC -isystem $GENODE_OPENSSL_API/include -isystem $GENODE_ZLIB_API/include -isystem $GENODE_JPEG_API/include -isystem $GENODE_ICONV_API/include -isystem $GENODE_MESA_API/include -isystem ${sysroot}/include -O2 -Wno-deprecated-declarations")

      set(CMAKE_EXE_LINKER_FLAGS_INIT "-m64 -nostdlib -Wl,-Ttext=0x01000000 -Wl,--gc-sections -Wl,--allow-shlib-undefined -Wl,--allow-multiple-definition -Wl,--dynamic-linker=ld.lib.so -Wl,--eh-frame-hdr -Wl,-rpath-link=$PWD/build/libs -Wl,-T -Wl,$GENODE_DYN_LD -Wl,--dynamic-list=$GENODE_DYN_DL -L$PWD/build/libs -L${sysroot}/lib")
      set(CMAKE_C_STANDARD_LIBRARIES "-Wl,--start-group -l:mesa-minimal.lib.so -l:libc.lib.so -l:libm.lib.so -l:stdcxx.lib.so -l:ld.lib.so $GENODE_LIBGCC -Wl,--end-group")
      set(CMAKE_CXX_STANDARD_LIBRARIES "-Wl,--start-group -l:mesa-minimal.lib.so -l:libc.lib.so -l:libm.lib.so -l:stdcxx.lib.so -l:ld.lib.so $GENODE_LIBGCC -Wl,--end-group")

      set(CMAKE_FIND_ROOT_PATH "${sysroot};$GENODE_OPENSSL_API;$GENODE_OPENSSL_BIN;$GENODE_ZLIB_API;$GENODE_ZLIB_BIN;$GENODE_JPEG_API;$GENODE_JPEG_BIN;$GENODE_ICONV_API;$GENODE_ICONV_BIN")
      set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
      set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
      set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
      set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
      set(CMAKE_DL_LIBS "")
      set(THREADS_PREFER_PTHREAD_FLAG OFF)
      set(CMAKE_THREAD_LIBS_INIT "")
      set(CMAKE_HAVE_THREADS_LIBRARY 1)
      set(CMAKE_USE_PTHREADS_INIT 1)
      EOF

            export PKG_CONFIG_LIBDIR="${sysroot}/lib/pkgconfig"
            export PKG_CONFIG_PATH="${sysroot}/lib/pkgconfig"

            cmake -S . -B build -G Ninja \
              -DCMAKE_TOOLCHAIN_FILE="$PWD/genode-tdesktop-toolchain.cmake" \
              -DCMAKE_BUILD_TYPE=Release \
              -DCMAKE_PREFIX_PATH="${sysroot}" \
              -DDESKTOP_APP_USE_PACKAGED=ON \
              -DDESKTOP_APP_USE_PANGO=OFF \
              -DDESKTOP_APP_DISABLE_CRASH_REPORTS=ON \
              -DDESKTOP_APP_DISABLE_AUTOUPDATE=ON \
              -DDESKTOP_APP_DISABLE_QT_PLUGINS=ON \
              -DDESKTOP_APP_USE_PACKAGED_FONTS=ON \
              -DTDESKTOP_API_ID=611335 \
              -DTDESKTOP_API_HASH=d524b414d21f4d37f08684c1df41ac9c \
              -DGENODE_QT6_API="$GENODE_QT6_API" \
              -DGENODE_QT6_BIN="$GENODE_QT6_BIN" \
              -DGENODE_QT6_COMP_BIN="$GENODE_QT6_COMP_BIN" \
              -DGENODE_QT6_TOOLS="$GENODE_QT6_TOOLS" \
              -DGENODE_QT6_SVG_LIB="${qt6SvgGenode}/lib/libQt6Svg.a" \
              -DGENODE_PLATFORM_DIR="${./tdesktop/platform}" \
              -DTDESKTOP_HOST_CODEGEN_DIR="${tdesktopHostCodegen}/bin" \
              -DGENODE_ZXCVBN_DICTGEN="$PWD/build/host-tools/zxcvbn_dictgen" \
              -DGENODE_ZXCVBN_TRANSLIT="$PWD/build/host-tools/zxcvbn_translit" \
              -DQSB_EXECUTABLE="${pkgs.qt6.qtshadertools}/bin/qsb" \
              -DOPENSSL_INCLUDE_DIR="$GENODE_OPENSSL_API/include" \
              -DOPENSSL_CRYPTO_LIBRARY="$GENODE_OPENSSL_BIN/libcrypto-minimal.lib.so" \
              -DOPENSSL_SSL_LIBRARY="$GENODE_OPENSSL_BIN/libssl-minimal.lib.so" \
              -DZLIB_INCLUDE_DIR="$GENODE_ZLIB_API/include" \
              -DZLIB_LIBRARY="$GENODE_ZLIB_BIN/zlib.lib.so" \
              -DJPEG_INCLUDE_DIR="$GENODE_JPEG_API/include" \
              -DJPEG_LIBRARY="$GENODE_JPEG_BIN/jpeg.lib.so" \
              -DIconv_INCLUDE_DIR="$GENODE_ICONV_API/include" \
              -DIconv_LIBRARY="$GENODE_ICONV_BIN/libiconv.lib.so" \
              -DBoost_INCLUDE_DIR="${sysroot}/include" \
              -DBoost_NO_BOOST_CMAKE=ON \
              -DDESKTOP_APP_TLOTTIE_LIBRARY="${sysroot}/lib/libtlottie.a" \
              -DDESKTOP_APP_TLOTTIE_INCLUDE_DIR="${sysroot}/include/tlottie" \
              -DDESKTOP_APP_TINYASR_LIBRARY="${sysroot}/lib/libtinyasr.a" \
              -DDESKTOP_APP_TINYASR_INCLUDE_DIR="${sysroot}/include/tinyasr" \
              -DDESKTOP_APP_TINYLID_LIBRARY="${sysroot}/lib/libtinylid.a" \
              -DDESKTOP_APP_TINYLID_INCLUDE_DIR="${sysroot}/include/tinylid" \
              -DDESKTOP_APP_TMATH_LIBRARY="${sysroot}/lib/libtmath_c.a" \
              -DDESKTOP_APP_TMATH_INCLUDE_DIR="${sysroot}/include/tmath" \
              -DDESKTOP_APP_TMARKDOWN_LIBRARY="${sysroot}/lib/libtmarkdown_c.a" \
              -DDESKTOP_APP_TMARKDOWN_INCLUDE_DIR="${sysroot}/include/tmarkdown" \
              -DDESKTOP_APP_WALLET_ENGINE_LIBRARY="${sysroot}/lib/libwallet_engine.a" \
              -DDESKTOP_APP_WALLET_ENGINE_INCLUDE_DIR="${sysroot}/include/wallet_engine" \
              -DDESKTOP_APP_QRCODE_LIBRARIES="${sysroot}/lib/libqrcodegencpp.a" \
              -DDESKTOP_APP_QRCODE_INCLUDE_DIRS="${sysroot}/include/qrcodegen"

            cmake --build build --target Telegram -j "$NIX_BUILD_CORES" -- -k 20

            TG_BIN="$(find build -maxdepth 3 -type f -name Telegram | head -n1)"
            genode_finalize_elf "$TG_BIN" build/Telegram.stripped build/Telegram.debug

            runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      cp build/Telegram.stripped "$out/bin/telegram_desktop"
      cp build/Telegram.debug "$out/bin/telegram_desktop.debug"
      runHook postInstall
    '';
  };

  configHid = hid.toHID {
    root = "config";
    attrs = {
      clipboard = true;
    };
    children = [
      {
        tag = "libc";
        attrs = {
          stdout = "/dev/log";
          stderr = "/dev/log";
          pipe = "/pipe";
          rtc = "/dev/rtc";
          socket = "/socket";
        };
        children = [
          {
            tag = "pthread";
            attrs = {
              placement = "single-cpu";
            };
          }
          {
            tag = "stack";
            attrs = {
              size = "960K";
            };
          }
        ];
      }
      {
        tag = "vfs";
        children = [
          {
            tag = "dir";
            name = "dev";
            children = [
              {
                tag = "device";
                children = [ { tag = "log"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "null"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "zero"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "gpu"; } ];
              }
              {
                tag = "device";
                children = [ { tag = "rtc"; } ];
              }
              {
                tag = "device";
                name = "random";
                children = [ { tag = "jitterentropy"; } ];
              }
              {
                tag = "device";
                name = "urandom";
                children = [ { tag = "jitterentropy"; } ];
              }
            ];
          }
          {
            tag = "dir";
            name = "pipe";
            children = [ { tag = "pipe"; } ];
          }
          {
            tag = "dir";
            name = "socket";
            children = [
              {
                tag = "lxip";
                attrs = {
                  dhcp = true;
                };
              }
            ];
          }
          {
            tag = "dir";
            name = "telegram";
            children = [
              {
                tag = "fs";
                attrs = {
                  label = "rw -> /";
                  writeable = true;
                };
              }
            ];
          }
          {
            tag = "dir";
            name = "tmp";
            children = [ { tag = "ram"; } ];
          }
          {
            tag = "tar";
            name = "qt6_dejavusans.tar";
          }
          {
            tag = "tar";
            name = "qt6_libqgenode.tar";
          }
          {
            tag = "tar";
            name = "qt6_libqjpeg.tar";
          }
        ];
      }
    ];
  };
in
genodeStdenv.mkSculptDepotPkg {
  pname = "telegram-desktop";
  version = tdVersion;
  binaryName = "telegram_desktop";
  inherit depotUser configHid;

  binaryDrv = telegramBinary;
  binaryPath = "bin/telegram_desktop";
  debugPath = "bin/telegram_desktop.debug";
  srcDir = ./tdesktop/platform;

  readme = "Native upstream Telegram Desktop ${tdVersion} (tdesktop + Qt 6.8.3 + FFmpeg + OpenAL + tde2e) for Sculpt OS (zero Linux kernel)";
  licenseText = "GPL-3.0-only with OpenSSL exception (Telegram Desktop)";

  runtimeSpec = {
    ram = "512M";
    caps = 1500;
    requires = [
      "file_system"
      "gui"
      "nic"
      "rtc"
      {
        service = "report";
        label = "shape";
      }
      {
        service = "report";
        label = "clipboard";
      }
      {
        service = "rom";
        label = "clipboard";
      }
      {
        service = "rom";
        label = "mesa_gpu.lib.so";
      }
      "timer"
    ];
    content = [
      "egl-minimal.lib.so"
      "expat.lib.so"
      "freetype.lib.so"
      "glapi-minimal.lib.so"
      "jpeg.lib.so"
      "libQt6Core.lib.so"
      "libQt6Gui.lib.so"
      "libQt6Network.lib.so"
      "libQt6OpenGL.lib.so"
      "libQt6OpenGLWidgets.lib.so"
      "libQt6Widgets.lib.so"
      "libc.lib.so"
      "libcrypto-minimal.lib.so"
      "libdrm.lib.so"
      "libiconv.lib.so"
      "libm.lib.so"
      "libpng.lib.so"
      "libqgenode.lib.so"
      "libssl-minimal.lib.so"
      "lxip.lib.so"
      "mesa-minimal.lib.so"
      "posix.lib.so"
      "qt6_component.lib.so"
      "qt6_dejavusans.tar"
      "qt6_libqgenode.tar"
      "qt6_libqjpeg.tar"
      "stdcxx.lib.so"
      "vfs.lib.so"
      "vfs_gpu.lib.so"
      "vfs_jitterentropy.lib.so"
      "vfs_lxip.lib.so"
      "vfs_pipe.lib.so"
      "zlib.lib.so"
      "telegram_desktop"
      "telegram_desktop.config"
    ];
  };

  genodeRawArchives = [ "qt6_dejavusans" ];
  genodeSrcArchives = [
    "expat"
    "freetype"
    "jpeg"
    "libc"
    "libdrm"
    "libiconv"
    "libpng"
    "mesa-minimal"
    "openssl-minimal"
    "posix"
    "qt6_base"
    "qt6_component"
    "stdcxx"
    "vfs"
    "vfs_gpu"
    "vfs_jitterentropy"
    "vfs_lxip"
    "vfs_pipe"
    "zlib"
  ];

  meta = with pkgs.lib; {
    description = "Native upstream Telegram Desktop ${tdVersion} ported to Sculpt OS (x86_64-genode, zero Linux kernel, zero VM)";
    homepage = "https://desktop.telegram.org";
    platforms = [ "x86_64-linux" ];
  };
}
