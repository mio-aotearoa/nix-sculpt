# Native Sculpt OS (`x86_64-genode`) Nix derivation that compiles `sculpt-telegram`
# (Qt 6.8.3 Widgets + official TDLib 1.8.72) DIRECTLY ON SCULPT OS — ZERO Linux kernel!
#
# Invoked inside Sculpt OS (base-hw) via:
#   /bin/nix build -L --no-link --print-out-paths -f /src/sculpt-telegram/build.nix
{
  srcDir ? /src/sculpt-telegram,
  sdkDir ? /sdk,
}:

let
  builderScript = builtins.toFile "build-sculpt-telegram-on-sculpt.sh" ''
    export PATH=/bin:/usr/bin
    export TMPDIR=/tmp
    export HOME=/nix/home

    echo "=== [1/4] Native toolchain versions on Sculpt OS (base-hw) ==="
    /bin/moc -v || true
    /bin/genode-x86-g++ --version || { echo "FAIL: genode-x86-g++ --version"; exit 1; }
    /bin/genode-x86-ld --version || true

    /bin/mkdir -p build "$out/bin"

    echo "=== [2/4] Running native Qt 6.8.3 moc on Sculpt OS ==="
    for hdr in td_worker main_window; do
      echo "MOC $hdr.h"
      /bin/moc \
        -I"$sdkDir/qt6/include" \
        -I"$sdkDir/qt6/include/QtCore" \
        -I"$sdkDir/qt6/include/QtGui" \
        -I"$sdkDir/qt6/include/QtWidgets" \
        "$srcDir/src/$hdr.h" -o "build/moc_$hdr.cpp" || { echo "FAIL: moc $hdr.h"; exit 1; }
    done

    echo "=== [3/4] Compiling sculpt-telegram C++17 sources with native GCC 14.2.0 on Sculpt OS ==="
    GCC_INC="$(/bin/genode-x86-g++ -print-file-name=include)"
    GCC_INC_FIXED="$(/bin/genode-x86-g++ -print-file-name=include-fixed)"
    LIBGCC="$(/bin/genode-x86-g++ -m64 -print-libgcc-file-name)"

    CXXFLAGS=(
      -m64 -fPIC -std=c++17 -O1
      -ffunction-sections -fdata-sections
      -D__FreeBSD__=12 -D__GENODE__ -nostdinc
      -fno-builtin-sin -fno-builtin-cos -fno-builtin-sinf -fno-builtin-cosf
      -DQT_NO_DEBUG -DQT_CORE_LIB -DQT_GUI_LIB -DQT_WIDGETS_LIB
      -I"$srcDir/src"
      -I"$sdkDir/tdlib/include"
      -I"$sdkDir/qt6/include"
      -I"$sdkDir/qt6/include/QtCore"
      -I"$sdkDir/qt6/include/QtGui"
      -I"$sdkDir/qt6/include/QtWidgets"
      -I"$sdkDir/qt6/mkspecs/genode-x86_64-g++"
      -isystem "$sdkDir/openssl/include"
      -isystem "$sdkDir/openssl/include/spec/64bit"
      -isystem "$sdkDir/zlib/include"
      -isystem "$sdkDir/stdcxx/include/stdcxx"
      -isystem "$sdkDir/stdcxx/include/stdcxx/std"
      -isystem "$sdkDir/stdcxx/include/stdcxx/c_global"
      -isystem "$sdkDir/stdcxx/include/spec/x86_64/stdcxx"
      -isystem "$sdkDir/libc/include/libc"
      -isystem "$sdkDir/libc/include/spec/x86_64/libc"
      -isystem "$sdkDir/libc/include/spec/x86/libc"
      -isystem "$sdkDir/libc/include/libc-genode"
      -isystem "$GCC_INC"
      -isystem "$GCC_INC_FIXED"
    )

    for pair in \
      "$srcDir/src/main.cpp:build/main.o" \
      "$srcDir/src/td_worker.cpp:build/td_worker.o" \
      "$srcDir/src/main_window.cpp:build/main_window.o" \
      "build/moc_td_worker.cpp:build/moc_td_worker.o" \
      "build/moc_main_window.cpp:build/moc_main_window.o"
    do
      src="''${pair%%:*}"
      obj="''${pair##*:}"
      echo "CXX $src"
      /bin/genode-x86-g++ "''${CXXFLAGS[@]}" -c "$src" -o "$obj" || { echo "FAIL: CXX $src"; exit 1; }
    done

    echo "=== [4/4] Linking native sculpt_telegram Genode ELF on Sculpt OS ==="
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
      if [ -f "$sdkDir/tdlib/lib/$lib" ]; then
        TD_LIBS+=("$sdkDir/tdlib/lib/$lib")
      fi
    done

    /bin/genode-x86-g++ \
      -m64 -nostdlib \
      -Wl,-Ttext=0x01000000 \
      -Wl,--gc-sections \
      -Wl,--allow-shlib-undefined \
      -Wl,--dynamic-linker=ld.lib.so \
      -Wl,--eh-frame-hdr \
      -Wl,-rpath-link="$sdkDir/libs" \
      -Wl,-T -Wl,"$sdkDir/ld/genode_dyn.ld" \
      -Wl,--dynamic-list="$sdkDir/ld/genode_dyn.dl" \
      build/main.o \
      build/td_worker.o \
      build/main_window.o \
      build/moc_td_worker.o \
      build/moc_main_window.o \
      -L"$sdkDir/libs" \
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
        "$LIBGCC" \
      -Wl,--end-group \
      -o build/sculpt_telegram.unstripped || { echo "FAIL: LD sculpt_telegram"; exit 1; }

    /bin/genode-x86-strip -o "$out/bin/sculpt_telegram" build/sculpt_telegram.unstripped || {
      echo "FAIL: strip sculpt_telegram"; exit 1;
    }

    echo "=== Auditing self-compiled sculpt_telegram ELF on Sculpt OS ==="
    /bin/genode-x86-readelf -d "$out/bin/sculpt_telegram"
    /bin/ls -lh "$out/bin/sculpt_telegram"
  '';
in
builtins.derivation {
  name = "sculpt-telegram-selfhosted-0.1.0";
  system = builtins.currentSystem;
  builder = "/bin/bash";
  args = [ builderScript ];
  inherit srcDir sdkDir;
}
