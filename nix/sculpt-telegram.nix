# Native Sculpt OS 26.10.1 Telegram Desktop Client (Qt 6.8.3 + official TDLib 1.8.72)
#
# Runs 100% natively on Genode's `base-hw` microkernel — ZERO Linux kernel, ZERO VM:
#   - UI:     Native Qt 6.8.3 Widgets (`libqgenode.lib.so` + `qt6_component.lib.so`)
#   - Engine: Official Telegram TDLib 1.8.72 (MTProto 2.0 + encrypted SQLite DB)
#   - Net:    Sculpt OS native `vfs_lxip` (DHCP TCP/IP) + `openssl-minimal` + `zlib`
#   - IPC/FS: Sculpt OS `vfs_pipe`, `vfs_jitterentropy`, `vfs_gpu`, writable `/telegram` FS
{
  pkgs,
  genodeSrc,
  genodeToolchain,
  genodeQt6Tools,
  sculptDepot,
  tdlibGenode,
  arch ? "x86_64",
  depotUser ? "nixsculpt",
}:

let
  toolArch = if arch == "x86_64" then "x86" else arch;
  pkgVersion = "0.1.0";

  telegramConfig = pkgs.writeText "sculpt_telegram.config" ''
    config | clipboard: yes
    + libc | stdout: /dev/log | stderr: /dev/log | pipe: /pipe | rtc: /dev/rtc | socket: /socket
      + pthread | placement: single-cpu
    + vfs
      + dir dev
        + device | + log
        + device | + null
        + device | + zero
        + device | + gpu
        + device | + rtc
        + device | + jitterentropy | name: random
        + device | + jitterentropy | name: urandom
      + dir pipe | + pipe
      + dir socket
        + lxip | dhcp: yes
      + dir telegram | + fs | label: rw -> / | writeable: yes
      + tar qt6_dejavusans.tar
      + tar qt6_libqgenode.tar
      + tar qt6_libqjpeg.tar
    -
  '';

  telegramRuntime = pkgs.writeText "sculpt_telegram.runtime" ''
    runtime | ram: 256M | caps: 1000 | binary: sculpt_telegram | config: sculpt_telegram.config

    + requires
      + file_system
      + gui
      + nic
      + rtc
      + report | label: shape
      + report | label: clipboard
      + rom    | label: clipboard
      + rom    | label: mesa_gpu.lib.so
      + timer

    + content
      + rom | label: egl-minimal.lib.so
      + rom | label: expat.lib.so
      + rom | label: freetype.lib.so
      + rom | label: glapi-minimal.lib.so
      + rom | label: jpeg.lib.so
      + rom | label: libQt6Core.lib.so
      + rom | label: libQt6Gui.lib.so
      + rom | label: libQt6Widgets.lib.so
      + rom | label: libc.lib.so
      + rom | label: libcrypto-minimal.lib.so
      + rom | label: libm.lib.so
      + rom | label: libpng.lib.so
      + rom | label: libqgenode.lib.so
      + rom | label: libssl-minimal.lib.so
      + rom | label: lxip.lib.so
      + rom | label: mesa-minimal.lib.so
      + rom | label: libdrm.lib.so
      + rom | label: posix.lib.so
      + rom | label: qt6_component.lib.so
      + rom | label: qt6_dejavusans.tar
      + rom | label: qt6_libqgenode.tar
      + rom | label: qt6_libqjpeg.tar
      + rom | label: stdcxx.lib.so
      + rom | label: vfs.lib.so
      + rom | label: vfs_gpu.lib.so
      + rom | label: vfs_jitterentropy.lib.so
      + rom | label: vfs_lxip.lib.so
      + rom | label: vfs_pipe.lib.so
      + rom | label: zlib.lib.so
      + rom | label: sculpt_telegram
      + rom | label: sculpt_telegram.config
    -
  '';
in
pkgs.stdenv.mkDerivation {
  pname = "sculpt-telegram";
  version = pkgVersion;

  src = ../examples/sculpt-telegram;

  nativeBuildInputs = with pkgs; [
    binutils
    genodeQt6Tools
    genodeToolchain
    tcl
  ];

  LANG = "C.UTF-8";
  LC_ALL = "C.UTF-8";

  hardeningDisable = [ "all" ];
  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
    runHook preBuild

    DEPOT="${sculptDepot}/depot/genodelabs"
    LIBC_API="$(find "$DEPOT/api/libc" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    STDCXX_API="$(find "$DEPOT/api/stdcxx" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    QT6_API="$(find "$DEPOT/api/qt6_base" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    OPENSSL_API="$(find "$DEPOT/api/openssl-minimal" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    ZLIB_API="$(find "$DEPOT/api/zlib" -mindepth 1 -maxdepth 1 -type d | head -n1)"

    LIBC_BIN="$(find "$DEPOT/bin/${arch}/libc" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    STDCXX_BIN="$(find "$DEPOT/bin/${arch}/stdcxx" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    QT6_BIN="$(find "$DEPOT/bin/${arch}/qt6_base" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    QT6_COMP_BIN="$(find "$DEPOT/bin/${arch}/qt6_component" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    OPENSSL_BIN="$(find "$DEPOT/bin/${arch}/openssl-minimal" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    ZLIB_BIN="$(find "$DEPOT/bin/${arch}/zlib" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    MESA_BIN="$(find "$DEPOT/bin/${arch}/mesa-minimal" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    BASE_BIN="$(find "$DEPOT/bin/${arch}/base-hw-pc" -mindepth 1 -maxdepth 1 -type d | head -n1)"

    CXX="${genodeToolchain}/bin/genode-${toolArch}-g++"
    STRIP="${genodeToolchain}/bin/genode-${toolArch}-strip"
    OBJCOPY="${genodeToolchain}/bin/genode-${toolArch}-objcopy"
    GCC_INC="$("$CXX" -print-file-name=include)"
    GCC_INC_FIXED="$("$CXX" -print-file-name=include-fixed)"
    LIBGCC="$("$CXX" -m64 -print-libgcc-file-name)"
    MOC="${genodeQt6Tools}/libexec/moc"

    mkdir -p build/libs

    # Collect target Genode .lib.so files into a single link directory
    for f in \
      "$BASE_BIN/ld.lib.so" \
      "$LIBC_BIN/libc.lib.so" \
      "$LIBC_BIN/libm.lib.so" \
      "$STDCXX_BIN/stdcxx.lib.so" \
      "$QT6_COMP_BIN/qt6_component.lib.so" \
      "$QT6_BIN/libQt6Core.lib.so" \
      "$QT6_BIN/libQt6Gui.lib.so" \
      "$QT6_BIN/libQt6Widgets.lib.so" \
      "$OPENSSL_BIN/libssl-minimal.lib.so" \
      "$OPENSSL_BIN/libcrypto-minimal.lib.so" \
      "$ZLIB_BIN/zlib.lib.so" \
      "$MESA_BIN/mesa-minimal.lib.so"
    do
      ln -sf "$f" "build/libs/$(basename "$f")"
    done

    # 1. Run Qt 6.8.3 moc on Q_OBJECT headers
    "$MOC" -I"$QT6_API/include" -I"$QT6_API/include/QtCore" -I"$QT6_API/include/QtGui" -I"$QT6_API/include/QtWidgets" \
      src/td_worker.h -o build/moc_td_worker.cpp
    "$MOC" -I"$QT6_API/include" -I"$QT6_API/include/QtCore" -I"$QT6_API/include/QtGui" -I"$QT6_API/include/QtWidgets" \
      src/main_window.h -o build/moc_main_window.cpp

    # 2. Cross-compile C++17 Qt6 + TDLib UI sources for Genode x86_64
    CXXFLAGS=(
      -std=c++17
      -O2
      -m64
      -fPIC
      -ffunction-sections
      -fdata-sections
      -D__FreeBSD__=12
      -D__GENODE__
      -DQT_NO_DEBUG
      -DQT_CORE_LIB
      -DQT_GUI_LIB
      -DQT_WIDGETS_LIB
      -nostdinc
      -fno-builtin-sin -fno-builtin-cos -fno-builtin-sinf -fno-builtin-cosf
      -Isrc
      -I"${tdlibGenode}/include"
      -I"$QT6_API/include"
      -I"$QT6_API/include/QtCore"
      -I"$QT6_API/include/QtGui"
      -I"$QT6_API/include/QtWidgets"
      -I"$QT6_API/mkspecs/genode-x86_64-g++"
      -isystem "$STDCXX_API/include/stdcxx"
      -isystem "$STDCXX_API/include/stdcxx/std"
      -isystem "$STDCXX_API/include/stdcxx/c_global"
      -isystem "$STDCXX_API/include/spec/${arch}/stdcxx"
      -isystem "$OPENSSL_API/include"
      -isystem "$OPENSSL_API/include/spec/64bit"
      -isystem "$ZLIB_API/include"
      -isystem "$LIBC_API/include/libc"
      -isystem "$LIBC_API/include/spec/${arch}/libc"
      -isystem "$LIBC_API/include/spec/x86/libc"
      -isystem "$LIBC_API/include/libc-genode"
      -isystem "$GCC_INC"
      -isystem "$GCC_INC_FIXED"
    )

    for src in src/main.cpp src/td_worker.cpp src/main_window.cpp build/moc_td_worker.cpp build/moc_main_window.cpp; do
      obj="build/$(basename "$src" .cpp).o"
      echo "CXX $src"
      "$CXX" "''${CXXFLAGS[@]}" -c "$src" -o "$obj"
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
    "$CXX" \
      -m64 \
      -nostdlib \
      -Wl,-Ttext=0x01000000 \
      -Wl,--gc-sections \
      -Wl,--allow-shlib-undefined \
      -Wl,--dynamic-linker=ld.lib.so \
      -Wl,--eh-frame-hdr \
      -Wl,-rpath-link=build/libs \
      -Wl,-T -Wl,"${genodeSrc}/repos/base/src/ld/genode_dyn.ld" \
      -Wl,--dynamic-list="${genodeSrc}/repos/base/src/ld/genode_dyn.dl" \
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
        "$LIBGCC" \
      -Wl,--end-group \
      -o build/sculpt_telegram.unstripped

    "$OBJCOPY" --only-keep-debug build/sculpt_telegram.unstripped build/sculpt_telegram.debug
    "$STRIP" build/sculpt_telegram.unstripped -o build/sculpt_telegram
    "$OBJCOPY" --add-gnu-debuglink=build/sculpt_telegram.debug build/sculpt_telegram

    # Verify native Genode ELF (must request ld.lib.so, zero Linux libc.so.6!)
    readelf -l -d build/sculpt_telegram | tee build/elf-info.txt
    grep -q 'Requesting program interpreter: ld.lib.so' build/elf-info.txt
    if grep -q 'libc\.so\.6' build/elf-info.txt; then
      echo "ERROR: Linux libc.so.6 leaked into native Genode binary!" >&2
      exit 1
    fi

    # Validate runtime & config HID files against Genode's official HID schema
    tclsh "${genodeSrc}/tool/hid" check \
      --schema "${genodeSrc}/repos/gems/src/app/depot_deploy/pkg_runtime.hsd" \
      "${telegramRuntime}"
    tclsh "${genodeSrc}/tool/hid" format "${telegramConfig}" > /dev/null

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    DEPOT="${sculptDepot}/depot/genodelabs"
    ver_of() {
      basename "$(find "$DEPOT/$1/$2" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    }

    mkdir -p \
      "$out/bin" \
      "$out/depot/${depotUser}/bin/${arch}/sculpt_telegram/${pkgVersion}" \
      "$out/depot/${depotUser}/raw/sculpt_telegram/${pkgVersion}" \
      "$out/depot/${depotUser}/src/sculpt_telegram/${pkgVersion}" \
      "$out/depot/${depotUser}/pkg/sculpt_telegram/${pkgVersion}"

    cp build/sculpt_telegram "$out/bin/sculpt_telegram"
    cp build/sculpt_telegram.debug "$out/bin/sculpt_telegram.debug"
    cp build/sculpt_telegram "$out/depot/${depotUser}/bin/${arch}/sculpt_telegram/${pkgVersion}/sculpt_telegram"
    cp "${telegramConfig}" "$out/depot/${depotUser}/raw/sculpt_telegram/${pkgVersion}/sculpt_telegram.config"
    cp -r src "$out/depot/${depotUser}/src/sculpt_telegram/${pkgVersion}/"
    touch "$out/depot/${depotUser}/src/sculpt_telegram/${pkgVersion}/used_apis"
    echo "Boost Software License 1.0 (TDLib) / MIT (Sculpt Telegram Qt6 UI)" \
      > "$out/depot/${depotUser}/src/sculpt_telegram/${pkgVersion}/LICENSE"
    cp "${telegramRuntime}" "$out/depot/${depotUser}/pkg/sculpt_telegram/${pkgVersion}/runtime"
    echo "Native Qt 6.8.3 + TDLib 1.8.72 Telegram Desktop client for Sculpt OS (zero Linux kernel)" \
      > "$out/depot/${depotUser}/pkg/sculpt_telegram/${pkgVersion}/README"

    {
      echo "genodelabs/raw/qt6_dejavusans/$(ver_of raw qt6_dejavusans)"
      for s in expat freetype jpeg libc libdrm libpng mesa-minimal openssl-minimal posix qt6_base qt6_component stdcxx vfs vfs_gpu vfs_jitterentropy vfs_lxip vfs_pipe zlib; do
        if [ -d "$DEPOT/src/$s" ]; then
          echo "genodelabs/src/$s/$(ver_of src "$s")"
        fi
      done
      echo "${depotUser}/raw/sculpt_telegram/${pkgVersion}"
      echo "${depotUser}/src/sculpt_telegram/${pkgVersion}"
    } > "$out/depot/${depotUser}/pkg/sculpt_telegram/${pkgVersion}/archives"

    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Native Qt 6.8.3 + official TDLib 1.8.72 Telegram Desktop client for Sculpt OS (zero Linux kernel, zero VM)";
    homepage = "https://core.telegram.org/tdlib";
    platforms = [ "x86_64-linux" ];
  };
}
