# Host Qt 6.8.3 cross-build tools for Genode / Sculpt OS 26.10.1
#
# Mirrors Genode's `tool/tool_chain_qt6` for `qtbase` (producing host `qmake`,
# `moc`, `rcc`, `uic`, `syncqt`, `cmake_automoc_parser`, and `Qt6*HostTools`
# CMake packages) built 100% from source offline.
{ pkgs }:

let
  qtVersion = "6.8.3";
in
pkgs.gcc14Stdenv.mkDerivation {
  pname = "genode-qt6-tools";
  version = qtVersion;

  src = pkgs.fetchurl {
    url = "https://download.qt.io/archive/qt/6.8/${qtVersion}/submodules/qtbase-everywhere-src-${qtVersion}.tar.xz";
    sha256 = "56001b905601bb9023d399f3ba780d7fa940f3e4861e496a7c490331f49e0b80";
  };

  nativeBuildInputs = with pkgs; [
    cmake
    ninja
    perl
    pkg-config
    python3
  ];

  # Keep Nix RPATH handling intact for host binaries, but disable fortify/stack-protector surprises
  hardeningDisable = [ "all" ];

  cmakeFlags = [
    "-GNinja"
    "-DQT_SILENCE_CMAKE_GENERATOR_WARNING=ON"
    "-DBUILD_WITH_PCH=OFF"
    "-DCMAKE_BUILD_TYPE=Release"
    "-DQT_BUILD_TESTS=OFF"
    "-DQT_BUILD_EXAMPLES=OFF"
    "-DFEATURE_androiddeployqt=OFF"
    "-DFEATURE_dbus=OFF"
    "-DFEATURE_eglfs=OFF"
    "-DFEATURE_fontconfig=OFF"
    "-DFEATURE_freetype=OFF"
    "-DFEATURE_glib=OFF"
    "-DFEATURE_libudev=OFF"
    "-DFEATURE_opengl=OFF"
    "-DINPUT_opengl=no"
    "-DFEATURE_system_libpng16=OFF"
    "-DFEATURE_system_pcre2=OFF"
    "-DFEATURE_system_zlib=OFF"
    "-DFEATURE_vulkan=OFF"
    "-DFEATURE_zstd=OFF"
    "-DQT_FEATURE_brotli=OFF"
    "-DQT_FEATURE_widgets=OFF"
  ];

  meta = with pkgs.lib; {
    description = "Host Qt ${qtVersion} cross-compilation tools for Genode / Sculpt OS";
    homepage = "https://www.qt.io/";
    license = licenses.lgpl3Only;
    platforms = [ "x86_64-linux" ];
  };
}
