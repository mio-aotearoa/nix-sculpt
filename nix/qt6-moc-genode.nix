# Cross-compile upstream Qt 6.8.3 Meta-Object Compiler (`moc`) natively for Sculpt OS (`x86_64-genode`)
#
# ZERO Linux kernel, ZERO VM: compiles `qtbase/src/tools/moc/*.cpp` directly from the
# upstream Qt 6.8.3 source tarball and links against Genode's `libQt6Core.lib.so`,
# `posix.lib.so`, `libc.lib.so`, `stdcxx.lib.so`, and `ld.lib.so`.
{
  pkgs,
  genodeStdenv,
  genodeQt6Tools,
}:

genodeStdenv.mkGenodePackage {
  pname = "qt6-moc-genode";
  version = genodeQt6Tools.version;
  src = genodeQt6Tools.src;

  buildPhase = ''
    runHook preBuild

    mkdir -p build/libs
    genode_populate_lib_dir build/libs
    POSIX_BIN="$(genode_depot_dir "bin/${genodeStdenv.arch}" posix)"
    ln -sf "$POSIX_BIN/posix.lib.so" build/libs/posix.lib.so

    # shellcheck disable=SC2206
    CXXFLAGS=(
      -std=c++17
      -O2
      -ffunction-sections
      -fdata-sections
      -DQT_MOC
      -DQT_NO_DEBUG
      -DQT_CORE_LIB
      -DQT_USE_QSTRINGBUILDER
      -DQT_NO_CAST_FROM_ASCII
      -DQT_NO_CAST_FROM_BYTEARRAY
      -DQT_NO_FOREACH
      -DQT_NO_QPAIR
      -DQT_USE_NODISCARD_FILE_OPEN
      -Isrc/tools/moc
      -Isrc/tools/shared
      -Isrc/3rdparty/tinycbor/src
      -I"$GENODE_QT6_API/include"
      -I"$GENODE_QT6_API/include/QtCore"
      -I"$GENODE_QT6_API/include/QtCore/${genodeQt6Tools.version}"
      -I"$GENODE_QT6_API/include/QtCore/${genodeQt6Tools.version}/QtCore"
      -I"$GENODE_QT6_API/mkspecs/genode-x86_64-g++"
      $GENODE_COMMON_FLAGS
      $GENODE_CXX_INC
    )

    MOC_SRCS=(
      src/tools/moc/collectjson.cpp
      src/tools/moc/generator.cpp
      src/tools/moc/main.cpp
      src/tools/moc/moc.cpp
      src/tools/moc/parser.cpp
      src/tools/moc/preprocessor.cpp
      src/tools/moc/token.cpp
    )

    OBJS=()
    for s in "''${MOC_SRCS[@]}"; do
      obj="build/$(basename "$s" .cpp).o"
      echo "CXX $s"
      "$GENODE_CXX" "''${CXXFLAGS[@]}" -c "$s" -o "$obj"
      OBJS+=("$obj")
    done

    echo "LD  build/moc"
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
        -l:libQt6Core.lib.so \
        -Wl,--no-as-needed \
        -l:posix.lib.so \
        -Wl,--as-needed \
        -l:libc.lib.so \
        -l:libm.lib.so \
        -l:stdcxx.lib.so \
        -l:ld.lib.so \
        "$GENODE_LIBGCC" \
      -Wl,--end-group \
      -o build/moc.unstripped

    genode_finalize_elf \
      build/moc.unstripped \
      build/moc \
      build/moc.debug

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    cp build/moc "$out/bin/moc"
    cp build/moc.debug "$out/bin/moc.debug"
    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Upstream Qt ${genodeQt6Tools.version} Meta-Object Compiler (moc) cross-compiled for Sculpt OS (x86_64-genode)";
    homepage = "https://www.qt.io/";
    license = licenses.lgpl3Only;
    platforms = [ "x86_64-linux" ];
  };
}
