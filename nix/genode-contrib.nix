{
  pkgs,
  genodeSrc,
  portsLock ? import ./ports-lock.nix { inherit pkgs; },
}:

let
  hostTools = import ./host-tools.nix { inherit pkgs; };
in
pkgs.stdenv.mkDerivation {
  pname = "genode-contrib-sculpt";
  version = "26.10.1";

  src = genodeSrc;

  nativeBuildInputs = hostTools.sculptBuildInputs ++ [
    pkgs.autoconf269
    pkgs.autogen
    pkgs.automake
    pkgs.libtool
    pkgs.texinfo
  ];

  dontConfigure = true;
  dontFixup = true;

  buildPhase = ''
        runHook preBuild

        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"

        # Writable copy of Genode tree so we can patch install.mk for offline git ports
        export WORK_GENODE="$TMPDIR/genode"
        cp -r . "$WORK_GENODE"
        chmod -R u+w "$WORK_GENODE"
        patchShebangs "$WORK_GENODE/tool"

        # Patch tool/ports/mk/install.mk so %.git and %.sparse-git resolve from
        # GENODE_CONTRIB_CACHE instead of hitting the network.
        python3 - "$WORK_GENODE/tool/ports/mk/install.mk" <<'PYEOF'
    import sys, pathlib

    p = pathlib.Path(sys.argv[1])
    text = p.read_text()

    old_git = """%.git:
    \t$(VERBOSE)test -n "$(REV($*))" ||\\
    \t\t($(ECHO) "Error: Undefined revision for $*"; false);
    \t$(VERBOSE)test -n "$(URL($*))" ||\\
    \t\t($(ECHO) "Error: Undefined URL for $*"; false);
    \t$(VERBOSE)dir=$(call _git_dir,$*);\\
    \t\ttest -d $$dir || $(MSG_DOWNLOAD)$(URL($*)); \\
    \t\ttest -d $$dir || git clone $(URL($*)) $$dir &> >(sed 's/^/$(MSG_GIT)/'); \\
    \t\t$(MSG_UPDATE)$$dir; \\
    \t\tcd $$dir && $(GIT) fetch && $(GIT) reset -q --hard HEAD && $(GIT) checkout -q $(REV($*))"""

    new_git = """%.git:
    \t$(VERBOSE)test -n "$(REV($*))" ||\\
    \t\t($(ECHO) "Error: Undefined revision for $*"; false);
    \t$(VERBOSE)test -n "$(URL($*))" ||\\
    \t\t($(ECHO) "Error: Undefined URL for $*"; false);
    \t$(VERBOSE)dir=$(call _git_dir,$*); \\
    \t\tport_name=$(notdir $(PORT:.port=)); \\
    \t\tcached_git=$(GENODE_CONTRIB_CACHE)/git_$${port_name}_$*_$(REV($*))_full; \\
    \t\tif [ -d "$$cached_git" ]; then \\
    \t\t  rm -rf "$$dir" && mkdir -p "$$dir" && cp -a "$$cached_git/." "$$dir/" && chmod -R u+w "$$dir"; \\
    \t\telse \\
    \t\t  echo "Error: missing offline git cache $$cached_git for $$port_name/$* ($(URL($*)))" >&2; exit 1; \\
    \t\tfi"""

    old_sparse = """%.sparse-git:
    \t$(VERBOSE)test -n "$(REV($*))" ||\\
    \t\t($(ECHO) "Error: Undefined revision for $*"; false);
    \t$(VERBOSE)test -n "$(URL($*))" ||\\
    \t\t($(ECHO) "Error: Undefined URL for $*"; false);
    \t$(VERBOSE)test -n "$(SPARSE_PATH($*))" ||\\
    \t\t($(ECHO) "Error: Undefined SPARSE_PATH for $*"; false);
    \t$(VERBOSE)dir=$(call _git_dir,$*);\\
    \t\tsparse_sane=$$(echo $(SPARSE_PATH($*)) |  sed -e 's-^/--') ;\\
    \t\ttest -d $$dir || ( $(MSG_DOWNLOAD)$(URL($*)); \\
    \t\t\ttmp=$$(mktemp -d); \\
    \t\t\tgit clone --depth 1 --filter=blob:none --sparse $(URL($*)) $$tmp &> >(sed 's/^/$(MSG_GIT)/'); \\
    \t\t\t$(GIT) -C $$tmp sparse-checkout set $$sparse_sane && \\
    \t\t\t$(GIT) -C $$tmp checkout -q $(REV($*)); \\
    \t\t\tmkdir -p $$dir; \\
    \t\t\tmv $$tmp/$$sparse_sane/* $$dir; rm -rf $$tmp; )"""

    new_sparse = """%.sparse-git:
    \t$(VERBOSE)test -n "$(REV($*))" ||\\
    \t\t($(ECHO) "Error: Undefined revision for $*"; false);
    \t$(VERBOSE)test -n "$(URL($*))" ||\\
    \t\t($(ECHO) "Error: Undefined URL for $*"; false);
    \t$(VERBOSE)test -n "$(SPARSE_PATH($*))" ||\\
    \t\t($(ECHO) "Error: Undefined SPARSE_PATH for $*"; false);
    \t$(VERBOSE)dir=$(call _git_dir,$*); \\
    \t\tsparse_sane=$$(echo $(SPARSE_PATH($*)) | sed -e 's-^/--'); \\
    \t\tsafe_sparse=$$(echo "$$sparse_sane" | tr '/' '_'); \\
    \t\tport_name=$(notdir $(PORT:.port=)); \\
    \t\tcached_git=$(GENODE_CONTRIB_CACHE)/git_$${port_name}_$*_$(REV($*))_$${safe_sparse}; \\
    \t\tif [ -d "$$cached_git/$$sparse_sane" ]; then \\
    \t\t  rm -rf "$$dir" && mkdir -p "$$dir" && cp -a "$$cached_git/$$sparse_sane/." "$$dir/" && chmod -R u+w "$$dir"; \\
    \t\telse \\
    \t\t  echo "Error: missing offline sparse-git cache $$cached_git/$$sparse_sane for $$port_name/$*" >&2; exit 1; \\
    \t\tfi"""

    assert old_git in text, "old_git block not found in install.mk"
    assert old_sparse in text, "old_sparse block not found in install.mk"
    text = text.replace(old_git, new_git, 1).replace(old_sparse, new_sparse, 1)
    p.write_text(text)
    PYEOF

        # Populate GENODE_CONTRIB_CACHE from Nix FODs
        export GENODE_CONTRIB_CACHE="$TMPDIR/contrib-cache"
        mkdir -p "$GENODE_CONTRIB_CACHE"

        ${pkgs.lib.concatMapStringsSep "\n" (f: ''
          ln -sf "${f.src}" "$GENODE_CONTRIB_CACHE/${f.cacheName}"
        '') portsLock.files}

        ${pkgs.lib.concatMapStringsSep "\n" (g: ''
          ln -s "${g.src}" "$GENODE_CONTRIB_CACHE/git_${g.cacheKey}"
        '') portsLock.gits}

        # Prepare all locked Sculpt ports offline into $out.
        # Run ports in parallel across cores, but keep each individual port's install.mk
        # single-threaded (avoids internal Make -j races in ports like ncurses).
        mkdir -p "$out"
        git init --quiet "$out"
        export CONTRIB_DIR="$out"
        printf '%s\n' ${pkgs.lib.concatStringsSep " " portsLock.ports} | \
          xargs -P "$NIX_BUILD_CORES" -I{} \
            make -f "$WORK_GENODE/tool/ports/prepare_port" CONTRIB_DIR="$out" {}

        # Clean up dummy git dir and cache dir from output
        rm -rf "$out/.git" "$out/cache"

        runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    # Already prepared directly in $out
    ls -la "$out"
    runHook postInstall
  '';

  meta = with pkgs.lib; {
    description = "Offline-prepared Genode contrib/ ports tree for Sculpt OS 26.10.1";
    platforms = [ "x86_64-linux" ];
  };
}
