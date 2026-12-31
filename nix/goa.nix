{
  pkgs,
  goaSrc,
  genodeSrc,
  genodeToolchain,
  sculptDepot ? null,
}:

let
  # Nix-packaged Goa SDK CLI (with patched shebangs and Nix-friendly PATH)
  goa = pkgs.stdenv.mkDerivation {
    pname = "genode-goa";
    version = "26.10";

    src = goaSrc;

    nativeBuildInputs = [ pkgs.makeWrapper ];
    buildInputs = with pkgs; [
      bash
      expect
      gnumake
      tcl
    ];

    dontBuild = true;

    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin" "$out/share"
      cp -r bin/goa "$out/bin/goa"
      cp -r share/goa "$out/share/goa"
      chmod -R u+w "$out"
      patchShebangs "$out/bin" "$out/share/goa"

      wrapProgram "$out/bin/goa" \
        --prefix PATH : "${
          pkgs.lib.makeBinPath (
            with pkgs;
            [
              bubblewrap
              cmake
              coreutils
              diffutils
              expect
              findutils
              gawk
              git
              gnugrep
              gnumake
              gnupatch
              gnupg
              gnused
              gnutar
              gzip
              meson
              ninja
              perl
              pkg-config
              python3
              tcl
              unzip
              wget
              xz
              genodeToolchain
            ]
          )
        }" \
        --set-default CROSS_DEV_PREFIX "${genodeToolchain}/bin/genode-x86-"
      runHook postInstall
    '';

    meta = with pkgs.lib; {
      description = "Goa SDK for developing, porting, and packaging Sculpt OS / Genode applications";
      homepage = "https://codeberg.org/genodelabs/goa";
      license = licenses.agpl3Only;
      platforms = [ "x86_64-linux" ];
    };
  };

  # Helper to build a Goa project from source against the Nix-built Genode toolchain & depot
  buildGoaPackage =
    {
      pname,
      version,
      src,
      arch ? "x86_64",
      depotUser ? "nixsculpt",
      extraNativeBuildInputs ? [ ],
      preGoaBuild ? "",
      meta ? { },
    }:
    assert sculptDepot != null;
    pkgs.stdenv.mkDerivation {
      inherit pname version src;

      nativeBuildInputs = [
        goa
        genodeToolchain
      ]
      ++ extraNativeBuildInputs;

      hardeningDisable = [ "all" ];
      dontConfigure = true;
      dontFixup = true;

      LANG = "C.UTF-8";
      LC_ALL = "C.UTF-8";

      buildPhase = ''
                runHook preBuild

                export HOME="$TMPDIR/home"
                mkdir -p "$HOME" "$TMPDIR/depot" "$TMPDIR/public"

                # Seed local Goa depot with our source-built Sculpt OS depot (api/src/bin/pkg)
                cp -a "${sculptDepot}/." "$TMPDIR/depot/"
                chmod -R u+w "$TMPDIR/depot"

        # Configure Goa for hermetic Nix sandbox execution (Nix provides the sandbox).
        # Note: allowed_paths / allowed_tools must be appended BEFORE setting path variables.
        printf '%s\n' \
          "lappend allowed_paths \"$TMPDIR\"" \
          'lappend allowed_paths "/nix/store"' \
          'lappend allowed_tools "/nix/store"' \
          'set arch "${arch}"' \
          'set depot_user "${depotUser}"' \
          "set depot_dir \"$TMPDIR/depot\"" \
          "set public_dir \"$TMPDIR/public\"" \
          'set versions_from_genode_dir "${genodeSrc}"' \
          'set cross_dev_prefix "${genodeToolchain}/bin/genode-x86-"' \
          "set jobs \"$NIX_BUILD_CORES\"" \
          > "$HOME/goarc"

                export DISABLE_SANDBOX=1
                export CROSS_DEV_PREFIX="${genodeToolchain}/bin/genode-x86-"

                ${preGoaBuild}

                goa build --arch ${arch} --jobs "$NIX_BUILD_CORES"
                goa export --arch ${arch} --jobs "$NIX_BUILD_CORES"

                runHook postBuild
      '';

      installPhase = ''
        runHook preInstall
        mkdir -p "$out/depot" "$out/bin"
        if [ -d "$TMPDIR/depot/${depotUser}" ]; then
          cp -aL "$TMPDIR/depot/${depotUser}" "$out/depot/"
        fi
        if [ -d "var/bin/${arch}" ]; then
          cp -aL "var/bin/${arch}/." "$out/bin/"
        fi
        runHook postInstall
      '';

      inherit meta;
    };
in
{
  inherit goa buildGoaPackage;
}
