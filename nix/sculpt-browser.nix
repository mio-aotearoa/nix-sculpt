# Native Sculpt OS 26.10.1 Web Browser (Qt 6.8.3 + litehtml 0.10 + QuickJS-NG 0.18.0 + libcurl/OpenSSL)
#
# Built using Nix-native `genodeStdenv.mkGenodePackage` and `genodeStdenv.mkSculptDepotPkg`
# with 100% structured Nix HID declarations (validated against `pkg_runtime.hsd` at build time).
# Runs directly on Genode's `base-hw` microkernel — ZERO Linux kernel, ZERO VM.
{
  pkgs,
  genodeStdenv,
  litehtmlGenode,
  quickjsGenode,
  depotUser ? "nixsculpt",
}:

let
  inherit (genodeStdenv) hid;
  pkgVersion = "0.1.0";

  browserBinary = genodeStdenv.mkGenodePackage {
    pname = "sculpt-browser-bin";
    version = pkgVersion;
    src = ../examples/sculpt-browser;

    buildPhase = ''
      runHook preBuild

      mkdir -p build
      genode_populate_lib_dir build/libs

      GENODE_CURL_API="$(genode_depot_dir api curl-minimal)"
      GENODE_CURL_BIN="$(genode_depot_dir "bin/$GENODE_ARCH" curl-minimal)"
      ln -sf "$GENODE_CURL_BIN/curl-minimal.lib.so" build/libs/curl-minimal.lib.so

      # 1. Run Qt 6.8.3 moc on Q_OBJECT headers
      for hdr in src/http_client.h src/html_view.h src/browser_window.h; do
        base="$(basename "$hdr" .h)"
        "$GENODE_MOC" \
          -Isrc \
          -I"${litehtmlGenode}/include" \
          -I"${quickjsGenode}/include" \
          -I"$GENODE_QT6_API/include" \
          -I"$GENODE_QT6_API/include/QtCore" \
          -I"$GENODE_QT6_API/include/QtGui" \
          -I"$GENODE_QT6_API/include/QtWidgets" \
          "$hdr" -o "build/moc_''${base}.cpp"
      done

      # 2. Cross-compile C++17 Qt6 + litehtml + QuickJS-NG + libcurl sources for Genode x86_64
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
        -I"${litehtmlGenode}/include"
        -I"${quickjsGenode}/include"
        -I"$GENODE_QT6_API/include" \
        -I"$GENODE_QT6_API/include/QtCore" \
        -I"$GENODE_QT6_API/include/QtGui" \
        -I"$GENODE_QT6_API/include/QtWidgets" \
        -I"$GENODE_QT6_API/mkspecs/genode-x86_64-g++" \
        -isystem "$GENODE_CURL_API/include" \
        -isystem "$GENODE_OPENSSL_API/include" \
        -isystem "$GENODE_ZLIB_API/include" \
        $GENODE_COMMON_FLAGS
        $GENODE_CXX_INC
      )

      SRCS=(
        src/main.cpp
        src/http_client.cpp
        src/js_engine.cpp
        src/html_view.cpp
        src/browser_window.cpp
        build/moc_http_client.cpp
        build/moc_html_view.cpp
        build/moc_browser_window.cpp
      )

      OBJS=()
      for src in "''${SRCS[@]}"; do
        obj="build/$(basename "$src" .cpp).o"
        echo "CXX $src"
        "$GENODE_CXX" "''${CXXFLAGS[@]}" -c "$src" -o "$obj"
        OBJS+=("$obj")
      done

      # 3. Link native Genode x86_64 ELF (interpreter: ld.lib.so, ZERO Linux kernel!)
      echo "LD  build/sculpt_browser"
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
        "''${OBJS[@]}" \
        -Lbuild/libs \
        -Wl,--start-group \
          "${litehtmlGenode}/lib/liblitehtml.a" \
          "${litehtmlGenode}/lib/libgumbo.a" \
          "${quickjsGenode}/lib/libqjs.a" \
          -l:libQt6Widgets.lib.so \
          -l:libQt6Gui.lib.so \
          -l:libQt6Core.lib.so \
          -l:curl-minimal.lib.so \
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
        -o build/sculpt_browser.unstripped

      genode_finalize_elf \
        build/sculpt_browser.unstripped \
        build/sculpt_browser \
        build/sculpt_browser.debug

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      cp build/sculpt_browser "$out/bin/sculpt_browser"
      cp build/sculpt_browser.debug "$out/bin/sculpt_browser.debug"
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
            name = "browser";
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
  pname = "sculpt-browser";
  version = pkgVersion;
  binaryName = "sculpt_browser";
  inherit depotUser configHid;

  binaryDrv = browserBinary;
  binaryPath = "bin/sculpt_browser";
  debugPath = "bin/sculpt_browser.debug";
  srcDir = ../examples/sculpt-browser/src;

  readme = "Native Qt 6.8.3 + litehtml 0.10 (HTML5/CSS3) + QuickJS-NG 0.18.0 (ES2023) + libcurl/OpenSSL web browser for Sculpt OS (zero Linux kernel)";
  licenseText = "BSD-3-Clause (litehtml) / MIT (QuickJS-NG & Sculpt Browser Qt6 UI)";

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
      "curl-minimal.lib.so"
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
      "libdrm.lib.so"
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
      "sculpt_browser"
      "sculpt_browser.config"
    ];
  };

  genodeRawArchives = [ "qt6_dejavusans" ];
  genodeSrcArchives = [
    "curl-minimal"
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
    description = "Native Qt 6.8.3 + litehtml 0.10 + QuickJS-NG 0.18.0 + libcurl/OpenSSL web browser for Sculpt OS (zero Linux kernel, zero VM)";
    homepage = "https://github.com/litehtml/litehtml";
    platforms = [ "x86_64-linux" ];
  };
}
