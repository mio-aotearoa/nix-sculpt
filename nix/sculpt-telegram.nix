# Native Sculpt OS 26.10.1 Telegram Desktop Client (Qt 6.8.3 + official TDLib 1.8.72)
#
# Built using Nix-native `genodeStdenv.mkGenodePackage` and `genodeStdenv.mkSculptDepotPkg`
# with 100% structured Nix HID declarations (validated against `pkg_runtime.hsd` at build time).
# Runs directly on Genode's `base-hw` microkernel — ZERO Linux kernel, ZERO VM.
{
  pkgs,
  genodeStdenv,
  tdlibGenode,
  depotUser ? "nixsculpt",
}:

let
  inherit (genodeStdenv) hid;
  pkgVersion = "0.1.0";

  # Stage 1: Cross-compile and link the native Genode x86_64 ELF binary (`ld.lib.so`)
  telegramBinary = genodeStdenv.mkGenodePackage {
    pname = "sculpt-telegram-bin";
    version = pkgVersion;
    src = ../examples/sculpt-telegram;

    buildPhase = ''
      runHook preBuild

      mkdir -p build
      genode_populate_lib_dir build/libs

      # 1. Run Qt 6.8.3 moc on Q_OBJECT headers
      for hdr in src/td_worker.h src/main_window.h; do
        base="$(basename "$hdr" .h)"
        "$GENODE_MOC" \
          -I"$GENODE_QT6_API/include" \
          -I"$GENODE_QT6_API/include/QtCore" \
          -I"$GENODE_QT6_API/include/QtGui" \
          -I"$GENODE_QT6_API/include/QtWidgets" \
          "$hdr" -o "build/moc_''${base}.cpp"
      done

      # 2. Cross-compile C++17 Qt6 + TDLib UI sources for Genode x86_64
      # shellcheck disable=SC2206
      CXXFLAGS=(
        -std=c++17
        -O2
        -ffunction-sections
        -fdata-sections
        -DQT_NO_DEBUG
        -DQT_CORE_LIB
        -DQT_GUI_LIB
        -DQT_WIDGETS_LIB
        -Isrc
        -I"${tdlibGenode}/include"
        -I"$GENODE_QT6_API/include"
        -I"$GENODE_QT6_API/include/QtCore"
        -I"$GENODE_QT6_API/include/QtGui"
        -I"$GENODE_QT6_API/include/QtWidgets"
        -I"$GENODE_QT6_API/mkspecs/genode-x86_64-g++"
        -isystem "$GENODE_OPENSSL_API/include"
        -isystem "$GENODE_ZLIB_API/include"
        $GENODE_COMMON_FLAGS
        $GENODE_CXX_INC
      )

      for src in src/main.cpp src/td_worker.cpp src/main_window.cpp build/moc_td_worker.cpp build/moc_main_window.cpp; do
        obj="build/$(basename "$src" .cpp).o"
        echo "CXX $src"
        "$GENODE_CXX" "''${CXXFLAGS[@]}" -c "$src" -o "$obj"
      done

      # 3. Link native Genode x86_64 ELF (interpreter: ld.lib.so, ZERO Linux kernel!)
      TD_LIBS=()
      for lib in \
        libtdjson_static.a \
        libtdjson_private.a \
        libtdclient.a \
        libtdcore.a \
        libtdapi.a \
        libtdnet.a \
        libtddb.a \
        libtdsqlite.a \
        libtdactor.a \
        libtdmtproto.a \
        libtde2e.a \
        libtdutils.a
      do
        if [ -f "${tdlibGenode}/lib/$lib" ]; then
          TD_LIBS+=("${tdlibGenode}/lib/$lib")
        fi
      done

      echo "LD  build/sculpt_telegram"
      "$GENODE_CXX" \
        -m64 \
        -nostdlib \
        -Wl,-Ttext=0x01000000 \
        -Wl,--gc-sections \
        -Wl,--allow-shlib-undefined \
        -Wl,--dynamic-linker=ld.lib.so \
        -Wl,--eh-frame-hdr \
        -Wl,-rpath-link=build/libs \
        -Wl,-T -Wl,"$GENODE_DYN_LD" \
        -Wl,--dynamic-list="$GENODE_DYN_DL" \
        build/main.o \
        build/td_worker.o \
        build/main_window.o \
        build/moc_td_worker.o \
        build/moc_main_window.o \
        -Lbuild/libs \
        -Wl,--start-group \
          "''${TD_LIBS[@]}" \
          -l:libQt6Widgets.lib.so \
          -l:libQt6Gui.lib.so \
          -l:libQt6Core.lib.so \
          -l:libssl-minimal.lib.so \
          -l:libcrypto-minimal.lib.so \
          -l:zlib.lib.so \
          -l:mesa-minimal.lib.so \
          -l:qt6_component.lib.so \
          -l:libc.lib.so \
          -l:libm.lib.so \
          -l:stdcxx.lib.so \
          -l:ld.lib.so \
          "$GENODE_LIBGCC" \
        -Wl,--end-group \
        -o build/sculpt_telegram.unstripped

      genode_finalize_elf \
        build/sculpt_telegram.unstripped \
        build/sculpt_telegram \
        build/sculpt_telegram.debug

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      cp build/sculpt_telegram "$out/bin/sculpt_telegram"
      cp build/sculpt_telegram.debug "$out/bin/sculpt_telegram.debug"
      runHook postInstall
    '';
  };

  # Declarative Sculpt VFS + libc HID config constructed from pure Nix data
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
                children = [
                  {
                    tag = "jitterentropy";
                    attrs = {
                      name = "random";
                    };
                  }
                ];
              }
              {
                tag = "device";
                children = [
                  {
                    tag = "jitterentropy";
                    attrs = {
                      name = "urandom";
                    };
                  }
                ];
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
# Stage 2: Package binary + validated structured HID into a Sculpt OS depot archive
genodeStdenv.mkSculptDepotPkg {
  pname = "sculpt-telegram";
  version = pkgVersion;
  binaryName = "sculpt_telegram";
  inherit depotUser configHid;

  binaryDrv = telegramBinary;
  binaryPath = "bin/sculpt_telegram";
  debugPath = "bin/sculpt_telegram.debug";
  srcDir = ../examples/sculpt-telegram/src;

  readme = "Native Qt 6.8.3 + TDLib 1.8.72 Telegram Desktop client for Sculpt OS (zero Linux kernel)";
  licenseText = "Boost Software License 1.0 (TDLib) / MIT (Sculpt Telegram Qt6 UI)";

  runtimeSpec = {
    ram = "256M";
    caps = 1000;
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
      "libQt6Widgets.lib.so"
      "libc.lib.so"
      "libcrypto-minimal.lib.so"
      "libm.lib.so"
      "libpng.lib.so"
      "libqgenode.lib.so"
      "libssl-minimal.lib.so"
      "lxip.lib.so"
      "mesa-minimal.lib.so"
      "libdrm.lib.so"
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
      "sculpt_telegram"
      "sculpt_telegram.config"
    ];
  };

  genodeRawArchives = [ "qt6_dejavusans" ];
  genodeSrcArchives = [
    "expat"
    "freetype"
    "jpeg"
    "libc"
    "libdrm"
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
    description = "Native Qt 6.8.3 + official TDLib 1.8.72 Telegram Desktop client for Sculpt OS (zero Linux kernel, zero VM)";
    homepage = "https://core.telegram.org/tdlib";
    platforms = [ "x86_64-linux" ];
  };
}
