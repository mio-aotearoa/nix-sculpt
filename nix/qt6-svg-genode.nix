# Upstream Qt 6.8.3 QtSvg (`qtsvg-everywhere-src-6.8.3.tar.xz`, matching Genode's
# `repos/libports/ports/qt6_svg.port`) cross-compiled natively for Genode x86_64
# as a static library (`libQt6Svg.a`) compatible with Sculpt OS's `qt6_base` 6.8.3.
{
  pkgs,
  genodeStdenv,
}:

let
  qtsvgSrc = pkgs.fetchurl {
    url = "https://download.qt.io/archive/qt/6.8/6.8.3/submodules/qtsvg-everywhere-src-6.8.3.tar.xz";
    sha256 = "35eb516460f00f264eb504baa253432384351cf23fb9980a5857190e8deef438";
  };
in
genodeStdenv.mkGenodePackage {
  pname = "qt6-svg-genode";
  version = "6.8.3";
  src = qtsvgSrc;

  buildPhase = ''
    runHook preBuild

    mkdir -p build/moc
    SVG_SRC="src/svg"

    # Generate moc files for Q_OBJECT headers in QtSvg
    for hdr in "$SVG_SRC"/*.h "$SVG_SRC"/animation/*.h; do
      [ -f "$hdr" ] || continue
      if grep -qE '\b(Q_OBJECT|Q_GADGET)\b' "$hdr"; then
        base="$(basename "$hdr" .h)"
        "$GENODE_MOC" \
          -DQT_NO_DEBUG \
          -DQT_CORE_LIB \
          -DQT_GUI_LIB \
          -DQT_SVG_LIB \
          -DQT_BUILD_SVG_LIB \
          -DQT_STATIC \
          -I"$SVG_SRC" \
          -I"$SVG_SRC/animation" \
          -I"$GENODE_QT6_API/include" \
          -I"$GENODE_QT6_API/include/QtCore" \
          -I"$GENODE_QT6_API/include/QtCore/6.8.3" \
          -I"$GENODE_QT6_API/include/QtCore/6.8.3/QtCore" \
          -I"$GENODE_QT6_API/include/QtGui" \
          -I"$GENODE_QT6_API/include/QtGui/6.8.3" \
          -I"$GENODE_QT6_API/include/QtGui/6.8.3/QtGui" \
          -I"$GENODE_QT6_API/include/QtSvg" \
          -I"$GENODE_QT6_API/include/QtSvg/6.8.3" \
          -I"$GENODE_QT6_API/include/QtSvg/6.8.3/QtSvg" \
          "$hdr" -o "build/moc/moc_''${base}.cpp"
      fi
    done

    # shellcheck disable=SC2206
    CXXFLAGS=(
      -std=c++17
      -O2
      -ffunction-sections
      -fdata-sections
      -DQT_NO_DEBUG
      -DQT_CORE_LIB
      -DQT_GUI_LIB
      -DQT_SVG_LIB
      -DQT_BUILD_SVG_LIB
      -DQT_ASCII_CAST_WARNINGS
      -DQT_MOC_COMPAT
      -DQT_USE_QSTRINGBUILDER
      -DQT_NO_CAST_TO_ASCII
      -Ibuild/moc
      -I"$SVG_SRC"
      -I"$SVG_SRC/animation"
      -I"$GENODE_QT6_API/include"
      -I"$GENODE_QT6_API/include/QtCore"
      -I"$GENODE_QT6_API/include/QtCore/6.8.3"
      -I"$GENODE_QT6_API/include/QtCore/6.8.3/QtCore"
      -I"$GENODE_QT6_API/include/QtGui"
      -I"$GENODE_QT6_API/include/QtGui/6.8.3"
      -I"$GENODE_QT6_API/include/QtGui/6.8.3/QtGui"
      -I"$GENODE_QT6_API/include/QtSvg"
      -I"$GENODE_QT6_API/include/QtSvg/6.8.3"
      -I"$GENODE_QT6_API/include/QtSvg/6.8.3/QtSvg"
      -I"$GENODE_QT6_API/mkspecs/genode-x86_64-g++"
      -isystem "$GENODE_ZLIB_API/include"
      $GENODE_COMMON_FLAGS
      $GENODE_CXX_INC
    )

    OBJS=()
    for src in "$SVG_SRC"/*.cpp "$SVG_SRC"/animation/*.cpp; do
      [ -f "$src" ] || continue
      base="$(basename "$src" .cpp)"
      obj="build/''${base}.o"
      echo "CXX $src"
      "$GENODE_CXX" "''${CXXFLAGS[@]}" -c "$src" -o "$obj" &
      OBJS+=("$obj")
    done
    wait

    # Compile any moc_*.cpp not directly #include'd by a .cpp file
    for moc in build/moc/moc_*.cpp; do
      [ -f "$moc" ] || continue
      mname="$(basename "$moc")"
      if ! grep -rq "$mname" "$SVG_SRC"; then
        obj="build/$(basename "$moc" .cpp).o"
        echo "CXX $moc"
        "$GENODE_CXX" "''${CXXFLAGS[@]}" -c "$moc" -o "$obj"
        OBJS+=("$obj")
      fi
    done

    "$GENODE_AR" rcs build/libQt6Svg.a "''${OBJS[@]}"
    "$GENODE_RANLIB" build/libQt6Svg.a

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib"
    cp build/libQt6Svg.a "$out/lib/libQt6Svg.a"
    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Upstream Qt 6.8.3 QtSvg cross-compiled natively for Genode x86_64";
    homepage = "https://www.qt.io/";
    platforms = [ "x86_64-linux" ];
  };
}
