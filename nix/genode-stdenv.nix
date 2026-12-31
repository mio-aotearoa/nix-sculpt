# Nix-native Genode / Sculpt OS 26.10.1 Cross-Compilation Environment & Depot Package Builders
#
# Provides idiomatic Nixpkgs-style abstractions for building native Genode binaries
# and Sculpt OS depot packages without duplicating toolchain paths, include flags,
# linker scripts, or manual depot boilerplate across derivations:
#
#   - `mkGenodeEnv`       : Nix-native shell/CMake cross-compilation setup for Genode x86_64
#   - `mkGenodePackage`   : Derivation builder with automatic Genode flags, ELF check (`ld.lib.so`,
#                           zero `libc.so.6`), and debug-symbol splitting
#   - `mkSculptDepotPkg`  : Declarative Sculpt OS depot archive builder (`bin/`, `raw/`, `src/`, `pkg/`)
#                           with structured Nix HID generation & build-time `pkg_runtime.hsd` check
{
  pkgs,
  genodeSrc,
  genodeToolchain,
  genodeQt6Tools,
  sculptDepot,
  arch ? "x86_64",
}:

let
  inherit (pkgs) lib;
  hid = import ./hid.nix { inherit lib; };
  toolArch = if arch == "x86_64" then "x86" else arch;

  ccBin = "${genodeToolchain}/bin/genode-${toolArch}-gcc";
  cxxBin = "${genodeToolchain}/bin/genode-${toolArch}-g++";
  arBin = "${genodeToolchain}/bin/genode-${toolArch}-ar";
  ranlibBin = "${genodeToolchain}/bin/genode-${toolArch}-ranlib";
  stripBin = "${genodeToolchain}/bin/genode-${toolArch}-strip";
  objcopyBin = "${genodeToolchain}/bin/genode-${toolArch}-objcopy";

  # Reusable bash helper sourced by Genode cross-builds to resolve depot API/bin dirs,
  # populate C/C++ flags, write a CMake toolchain file, and verify native Genode ELFs.
  genodeEnvScript = pkgs.writeText "genode-env.sh" ''
    export GENODE_ARCH="${arch}"
    export GENODE_TOOL_ARCH="${toolArch}"
    export GENODE_SRC="${genodeSrc}"
    export GENODE_DEPOT="${sculptDepot}/depot/genodelabs"
    export GENODE_CC="${ccBin}"
    export GENODE_CXX="${cxxBin}"
    export GENODE_AR="${arBin}"
    export GENODE_RANLIB="${ranlibBin}"
    export GENODE_STRIP="${stripBin}"
    export GENODE_OBJCOPY="${objcopyBin}"
    export GENODE_QT6_TOOLS="${genodeQt6Tools}"
    export GENODE_MOC="${genodeQt6Tools}/libexec/moc"
    export GENODE_DYN_LD="${genodeSrc}/repos/base/src/ld/genode_dyn.ld"
    export GENODE_DYN_DL="${genodeSrc}/repos/base/src/ld/genode_dyn.dl"

    genode_depot_dir() {
      local kind="$1"
      local name="$2"
      find "$GENODE_DEPOT/$kind/$name" -mindepth 1 -maxdepth 1 -type d | head -n1
    }

    genode_depot_ver() {
      basename "$(genode_depot_dir "$1" "$2")"
    }

    export GENODE_LIBC_API="$(genode_depot_dir api libc)"
    export GENODE_STDCXX_API="$(genode_depot_dir api stdcxx)"
    export GENODE_OPENSSL_API="$(genode_depot_dir api openssl-minimal)"
    export GENODE_ZLIB_API="$(genode_depot_dir api zlib)"
    export GENODE_QT6_API="$(genode_depot_dir api qt6_base)"

    export GENODE_BASE_BIN="$(genode_depot_dir "bin/${arch}" base-hw-pc)"
    export GENODE_LIBC_BIN="$(genode_depot_dir "bin/${arch}" libc)"
    export GENODE_STDCXX_BIN="$(genode_depot_dir "bin/${arch}" stdcxx)"
    export GENODE_OPENSSL_BIN="$(genode_depot_dir "bin/${arch}" openssl-minimal)"
    export GENODE_ZLIB_BIN="$(genode_depot_dir "bin/${arch}" zlib)"
    export GENODE_MESA_BIN="$(genode_depot_dir "bin/${arch}" mesa-minimal)"
    export GENODE_QT6_BIN="$(genode_depot_dir "bin/${arch}" qt6_base)"
    export GENODE_QT6_COMP_BIN="$(genode_depot_dir "bin/${arch}" qt6_component)"

    export GENODE_GCC_INC="$("$GENODE_CXX" -print-file-name=include)"
    export GENODE_GCC_INC_FIXED="$("$GENODE_CXX" -print-file-name=include-fixed)"
    export GENODE_LIBGCC="$("$GENODE_CXX" -m64 -print-libgcc-file-name)"

    export GENODE_COMMON_FLAGS="-m64 -fPIC -D__FreeBSD__=12 -D__GENODE__ -nostdinc -fno-builtin-sin -fno-builtin-cos -fno-builtin-sinf -fno-builtin-cosf"
    export GENODE_C_INC="-isystem $GENODE_OPENSSL_API/include/spec/64bit -isystem $GENODE_LIBC_API/include/libc -isystem $GENODE_LIBC_API/include/spec/${arch}/libc -isystem $GENODE_LIBC_API/include/spec/x86/libc -isystem $GENODE_LIBC_API/include/libc-genode -isystem $GENODE_GCC_INC -isystem $GENODE_GCC_INC_FIXED"
    export GENODE_CXX_INC="-isystem $GENODE_STDCXX_API/include/stdcxx -isystem $GENODE_STDCXX_API/include/stdcxx/std -isystem $GENODE_STDCXX_API/include/stdcxx/c_global -isystem $GENODE_STDCXX_API/include/spec/${arch}/stdcxx $GENODE_C_INC"

    genode_write_cmake_toolchain() {
      local out_file="$1"
      local extra_cflags="''${2:-}"
      local extra_cxxflags="''${3:-}"
      printf '%s\n' \
        'set(CMAKE_SYSTEM_NAME Generic)' \
        'set(CMAKE_SYSTEM_PROCESSOR ${arch})' \
        'set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)' \
        "set(CMAKE_C_COMPILER \"$GENODE_CC\")" \
        "set(CMAKE_CXX_COMPILER \"$GENODE_CXX\")" \
        "set(CMAKE_AR \"$GENODE_AR\")" \
        "set(CMAKE_RANLIB \"$GENODE_RANLIB\")" \
        "set(CMAKE_C_FLAGS_INIT \"$GENODE_COMMON_FLAGS $GENODE_C_INC $extra_cflags\")" \
        "set(CMAKE_CXX_FLAGS_INIT \"$GENODE_COMMON_FLAGS $GENODE_CXX_INC $extra_cxxflags\")" \
        'set(THREADS_PREFER_PTHREAD_FLAG OFF)' \
        'set(CMAKE_THREAD_LIBS_INIT "")' \
        'set(CMAKE_HAVE_THREADS_LIBRARY 1)' \
        'set(CMAKE_USE_WIN32_THREADS_INIT 0)' \
        'set(CMAKE_USE_PTHREADS_INIT 1)' \
        'set(THREADS_HAVE_PTHREAD_ARG OFF)' \
        > "$out_file"
    }

    # Collect standard Genode runtime .lib.so files into a link directory
    genode_populate_lib_dir() {
      local dir="$1"
      mkdir -p "$dir"
      for f in \
        "$GENODE_BASE_BIN/ld.lib.so" \
        "$GENODE_LIBC_BIN/libc.lib.so" \
        "$GENODE_LIBC_BIN/libm.lib.so" \
        "$GENODE_STDCXX_BIN/stdcxx.lib.so" \
        "$GENODE_OPENSSL_BIN/libssl-minimal.lib.so" \
        "$GENODE_OPENSSL_BIN/libcrypto-minimal.lib.so" \
        "$GENODE_ZLIB_BIN/zlib.lib.so" \
        "$GENODE_MESA_BIN/mesa-minimal.lib.so" \
        "$GENODE_QT6_COMP_BIN/qt6_component.lib.so" \
        "$GENODE_QT6_BIN/libQt6Core.lib.so" \
        "$GENODE_QT6_BIN/libQt6Gui.lib.so" \
        "$GENODE_QT6_BIN/libQt6Widgets.lib.so" \
        "$GENODE_QT6_BIN/libQt6Network.lib.so"
      do
        if [ -f "$f" ]; then
          ln -sf "$f" "$dir/$(basename "$f")"
        fi
      done
    }

    # Strip a Genode ELF with split debuglink and assert native ld.lib.so (no Linux libc.so.6)
    genode_finalize_elf() {
      local unstripped="$1"
      local stripped="$2"
      local debug_out="$3"
      "$GENODE_OBJCOPY" --only-keep-debug "$unstripped" "$debug_out"
      "$GENODE_STRIP" "$unstripped" -o "$stripped"
      "$GENODE_OBJCOPY" --add-gnu-debuglink="$debug_out" "$stripped"

      local info
      info="$(readelf -l -d "$stripped")"
      printf '%s\n' "$info"
      printf '%s\n' "$info" | grep -q 'Requesting program interpreter: ld.lib.so'
      if printf '%s\n' "$info" | grep -q 'libc\.so\.6'; then
        echo "ERROR: Linux libc.so.6 leaked into native Genode ELF $stripped!" >&2
        return 1
      fi
    }
  '';

  # Nixpkgs-style derivation builder for native Genode x86_64 binaries/libraries.
  mkGenodePackage =
    args@{
      nativeBuildInputs ? [ ],
      preBuild ? "",
      ...
    }:
    pkgs.stdenv.mkDerivation (
      (removeAttrs args [
        "nativeBuildInputs"
        "preBuild"
      ])
      // {
        nativeBuildInputs = [
          pkgs.binutils
          genodeToolchain
          genodeQt6Tools
          pkgs.tcl
        ]
        ++ nativeBuildInputs;

        hardeningDisable = [ "all" ];
        dontConfigure = args.dontConfigure or true;
        dontFixup = args.dontFixup or true;
        LANG = "C.UTF-8";
        LC_ALL = "C.UTF-8";

        preBuild = ''
          source "${genodeEnvScript}"
          ${preBuild}
        '';
      }
    );

  # Pure Nix builder that packages a native Genode ELF + structured HID runtime/config
  # into a complete, schema-validated Sculpt OS 26.10 depot archive (`depot/<user>/{bin,raw,src,pkg}`).
  mkSculptDepotPkg =
    {
      pname,
      version,
      binaryName ? pname,
      depotUser ? "nixsculpt",
      readme,
      licenseText,
      binaryDrv,
      binaryPath ? "bin/${binaryName}",
      debugPath ? null,
      srcDir ? null,
      configName ? "${binaryName}.config",
      configHid ? null,
      runtimeSpec,
      genodeSrcArchives ? [ ],
      genodeRawArchives ? [ ],
      meta ? { },
    }:
    let
      runtimeHid = hid.mkRuntimeHID (
        runtimeSpec
        // {
          binary = binaryName;
          config = if configHid != null then configName else (runtimeSpec.config or null);
        }
      );

      validatedRuntime = hid.checkHID {
        inherit pkgs genodeSrc;
        name = "${pname}-runtime";
        hidText = runtimeHid;
        schema = "repos/gems/src/app/depot_deploy/pkg_runtime.hsd";
      };

      validatedConfig =
        if configHid != null then
          hid.checkHID {
            inherit pkgs genodeSrc;
            name = "${pname}-config";
            hidText = configHid;
            schema = null;
          }
        else
          null;
    in
    pkgs.runCommand "${pname}-${version}"
      {
        inherit meta;
        passthru = {
          inherit
            binaryDrv
            runtimeHid
            configHid
            validatedRuntime
            validatedConfig
            depotUser
            version
            ;
          pkgRef = "${depotUser}/pkg/${binaryName}/${version}";
        };
      }
      ''
        source "${genodeEnvScript}"

        mkdir -p \
          "$out/bin" \
          "$out/depot/${depotUser}/bin/${arch}/${binaryName}/${version}" \
          "$out/depot/${depotUser}/raw/${binaryName}/${version}" \
          "$out/depot/${depotUser}/src/${binaryName}/${version}" \
          "$out/depot/${depotUser}/pkg/${binaryName}/${version}"

        cp "${binaryDrv}/${binaryPath}" "$out/bin/${binaryName}"
        cp "${binaryDrv}/${binaryPath}" "$out/depot/${depotUser}/bin/${arch}/${binaryName}/${version}/${binaryName}"
        ${lib.optionalString (debugPath != null) ''
          cp "${binaryDrv}/${debugPath}" "$out/bin/${binaryName}.debug"
        ''}

        ${lib.optionalString (validatedConfig != null) ''
          cp "${validatedConfig}" "$out/depot/${depotUser}/raw/${binaryName}/${version}/${configName}"
        ''}

        ${lib.optionalString (srcDir != null) ''
          cp -r "${srcDir}/." "$out/depot/${depotUser}/src/${binaryName}/${version}/src/"
        ''}
        touch "$out/depot/${depotUser}/src/${binaryName}/${version}/used_apis"
        printf '%s\n' ${lib.escapeShellArg licenseText} \
          > "$out/depot/${depotUser}/src/${binaryName}/${version}/LICENSE"

        cp "${validatedRuntime}" "$out/depot/${depotUser}/pkg/${binaryName}/${version}/runtime"
        printf '%s\n' ${lib.escapeShellArg readme} \
          > "$out/depot/${depotUser}/pkg/${binaryName}/${version}/README"

        {
          ${lib.concatMapStringsSep "\n" (r: ''
            echo "genodelabs/raw/${r}/$(genode_depot_ver raw "${r}")"
          '') genodeRawArchives}
          ${lib.concatMapStringsSep "\n" (s: ''
            if [ -d "$GENODE_DEPOT/src/${s}" ]; then
              echo "genodelabs/src/${s}/$(genode_depot_ver src "${s}")"
            fi
          '') genodeSrcArchives}
          ${lib.optionalString (validatedConfig != null) ''
            echo "${depotUser}/raw/${binaryName}/${version}"
          ''}
          echo "${depotUser}/src/${binaryName}/${version}"
        } > "$out/depot/${depotUser}/pkg/${binaryName}/${version}/archives"
      '';
in
{
  inherit
    arch
    toolArch
    genodeEnvScript
    mkGenodePackage
    mkSculptDepotPkg
    hid
    ;
}
