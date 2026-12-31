{
  pkgs,
  infuseSrc,
  genodeSrc,
  genodeToolchain,
  genodeContrib,
  sculptDepot,
  goaLib,
  extraScope ? { },
}:

let
  inherit (pkgs) lib;
  infuse = (import infuseSrc { inherit lib; }).v1.infuse;
  hid = import ./hid.nix { inherit lib; };

  # Auto-discover SixOS-style `svcs/by-name/<name>/service.nix` using a scoped fixpoint
  # so every service supports `.override` and `infuse` (`__input`, `__assign`, `__append`).
  loadServicesDir =
    dir:
    let
      entries = builtins.readDir dir;
      svcNames = lib.filter (
        name: entries.${name} == "directory" && builtins.pathExists (dir + "/${name}/service.nix")
      ) (builtins.attrNames entries);
    in
    lib.makeScope lib.callPackageWith (
      self:
      {
        inherit
          lib
          pkgs
          infuse
          hid
          goaLib
          ;
      }
      // extraScope
      // lib.genAttrs svcNames (name: self.callPackage (dir + "/${name}/service.nix") { })
    );

  # Topologically / transitively resolve `enabledServices` via explicit `dependsOn` edges
  # (analogous to SixOS / s6-rc service bundles).
  resolveServiceGraph =
    svcs: roots:
    let
      step =
        visited: queue:
        if queue == [ ] then
          visited
        else
          let
            cur = builtins.head queue;
            rest = builtins.tail queue;
          in
          if builtins.elem cur visited then
            step visited rest
          else
            let
              svc = svcs.${cur} or (throw "nix-sculpt sixos target: unknown service '${cur}' in svcs/by-name/");
              deps = svc.dependsOn or [ ];
            in
            step (visited ++ [ cur ]) (deps ++ rest);
    in
    step [ ] roots;

  # Build a Sculpt OS target closure from a base target + list of SixOS `infuse` infusions.
  # Outputs `{ target, image, toplevel, deployHid, sculptSpec, services }` so callers can
  # inspect or further infuse any layer.
  mkTarget =
    {
      svcsDir ? ../svcs/by-name,
      infusions ? [ ],
    }:
    let
      baseSvcs = loadServicesDir svcsDir;

      # Plain attrset of callable service definitions (without makeScope meta attrs)
      svcAttrNames = lib.filter (
        n:
        !(builtins.elem n [
          "callPackage"
          "newScope"
          "overrideScope"
          "packages"
          "lib"
          "pkgs"
          "infuse"
          "hid"
          "goaLib"
        ])
        && !(extraScope ? ${n})
      ) (builtins.attrNames baseSvcs);

      baseTarget = {
        hostName = "sixos-sculpt";
        arch = "x86_64";
        board = "pc";
        kernel = "hw";
        gpu = "intel";
        sculptVersion = "26.10";

        depot = {
          user = "genodelabs";
          mode = "tar";
          source = sculptDepot;
          providers = [
            "genodelabs"
          ];
        };

        imports = [ "pkg/sculpt_drivers-pc" ];
        presets = [
          "empty"
          "window_manager"
          "nano3d"
        ];
        menuOptions = [
          "black_hole"
          "audio"
          "mixer"
          "system_clock"
          "acpi_support"
          "recall_fs"
          "touchpad"
          "log_view"
          "window_manager"
          "system_shell"
        ];
        extraPresets = { };
        extraConfig = { };
        network.wifi = { };

        enabledServices = [ ];
        svcs = lib.genAttrs svcAttrNames (n: baseSvcs.${n});
      };

      # Apply user infusions sequentially via amjoseph/infuse.nix
      target = infuse baseTarget infusions;

      activeNames = resolveServiceGraph target.svcs target.enabledServices;
      activeSvcs = map (n: target.svcs.${n}) activeNames;

      # Also resolve services referenced by structured `extraPresets.*.services` so their
      # custom depot packages (`goaPackages`) are bundled offline into `depot.tar`.
      presetSvcNamesAll = lib.unique (
        lib.concatMap (
          preset:
          if builtins.isAttrs preset then resolveServiceGraph target.svcs (preset.services or [ ]) else [ ]
        ) (lib.attrValues target.extraPresets)
      );
      presetSvcsAll = map (n: target.svcs.${n}) presetSvcNamesAll;

      # Collect Sculpt deploy options, child nodes, Goa packages, and extra config from active services
      deployOptions = lib.unique (lib.concatMap (s: s.options or [ ]) activeSvcs);
      menuOptions = lib.unique (target.menuOptions ++ lib.concatMap (s: s.menuOptions or [ ]) activeSvcs);
      goaPackages = lib.unique (lib.concatMap (s: s.goaPackages or [ ]) (activeSvcs ++ presetSvcsAll));
      serviceExtraConfig = lib.foldl' (acc: s: acc // (s.extraConfig or { })) { } activeSvcs;

      svcChildren =
        svcsList:
        lib.concatMap (
          s: if (s.child or null) == null then [ ] else [ (s.child // { name = s.child.name or s.name; }) ]
        ) svcsList;

      deployHid = hid.mkDeployHID {
        info = "SixOS-style infused Sculpt OS target (${target.hostName})";
        options = deployOptions;
        children = svcChildren activeSvcs;
      };

      # Render structured Nix presets (`{ info?, options?, services?, children? }`) or raw HID strings.
      # Presets referencing `services` reuse `target.svcs` directly so infuse.nix overrides propagate.
      renderedExtraPresets = lib.mapAttrs (
        name: preset:
        if builtins.isString preset then
          preset
        else
          let
            presetSvcNames = resolveServiceGraph target.svcs (preset.services or [ ]);
            presetSvcs = map (n: target.svcs.${n}) presetSvcNames;
            presetOptions = lib.unique (
              lib.concatMap (s: s.options or [ ]) presetSvcs ++ (preset.options or [ ])
            );
            extraChildList =
              if builtins.isAttrs (preset.children or { }) then
                lib.mapAttrsToList (cname: c: c // { name = cname; }) (preset.children or { })
              else
                preset.children or [ ];
          in
          hid.mkDeployHID {
            info = preset.info or name;
            options = presetOptions;
            children = svcChildren presetSvcs ++ extraChildList;
          }
      ) target.extraPresets;

      sculptSpec = ''
        # Generated by nix-sculpt (SixOS/infuse target '${target.hostName}')
        platform: ${target.board}
        system:   ${target.board}
        gpu:      ${target.gpu}

        ${lib.concatMapStringsSep "\n" (imp: "import: ${imp}") target.imports}
        ${lib.optionalString (menuOptions != [ ]) "option: ${lib.concatStringsSep " " menuOptions}"}
        depot: ${lib.concatStringsSep " " target.depot.providers}
        presets: ${lib.concatStringsSep " " target.presets}
      '';

      wifiHid =
        if target.network.wifi != { } then
          hid.toHID {
            root = "wifi_config";
            children = lib.mapAttrsToList (ssid: net: {
              tag = "network";
              attrs = {
                inherit ssid;
              }
              // lib.optionalAttrs ((net.passphrase or null) != null) { passphrase = net.passphrase; }
              // lib.optionalAttrs ((net.protection or null) != null) { protection = net.protection; };
            }) target.network.wifi;
          }
        else
          null;

      configFiles = {
        "deploy" = deployHid;
      }
      // lib.optionalAttrs (wifiHid != null) { "wifi" = wifiHid; }
      // serviceExtraConfig
      // target.extraConfig;

      image = import ./sculpt-image.nix {
        inherit
          pkgs
          genodeSrc
          genodeToolchain
          genodeContrib
          ;
        sculptDepot = target.depot.source;
        kernel = target.kernel;
        board = target.board;
        arch = target.arch;
        depotUser = target.depot.user;
        depotMode = target.depot.mode;
        sculptProfileName = target.hostName;
        sculptProfileContent = sculptSpec;
        deployHidContent = deployHid;
        extraPresets = renderedExtraPresets;
        extraDepotPackages = goaPackages;
      };

      manifestFile = pkgs.writeText "sculpt-manifest.json" (
        builtins.toJSON {
          inherit (target)
            hostName
            board
            kernel
            arch
            gpu
            sculptVersion
            ;
          style = "sixos-infuse";
          depotUser = target.depot.user;
          activeServices = activeNames;
          deployOptions = deployOptions;
          packages = map (p: p.pname or (builtins.baseNameOf (toString p))) goaPackages;
        }
      );

      writtenConfigFiles = lib.mapAttrs (
        name: content: pkgs.writeText "sculpt-cfg-${lib.replaceStrings [ "/" ] [ "_" ] name}" content
      ) configFiles;

      toplevel =
        pkgs.runCommand "sculpt-target-${target.hostName}-${target.sculptVersion}"
          {
            nativeBuildInputs = [ pkgs.tcl ];
            LANG = "C.UTF-8";
            LC_ALL = "C.UTF-8";
          }
          ''
            mkdir -p "$out/boot" "$out/config/${target.sculptVersion}" "$out/depot"

            cp -r "${image}/boot/." "$out/boot/"
            ln -s "${image}/sculpt.img" "$out/sculpt.img"

            ${lib.concatStringsSep "\n" (
              lib.mapAttrsToList (name: file: ''
                mkdir -p "$(dirname "$out/config/${target.sculptVersion}/${name}")"
                cp "${file}" "$out/config/${target.sculptVersion}/${name}"
              '') writtenConfigFiles
            )}

            ${pkgs.tcl}/bin/tclsh "${genodeSrc}/tool/hid" check \
              --schema "${genodeSrc}/repos/gems/src/app/depot_deploy/deploy.hsd" \
              "$out/config/${target.sculptVersion}/deploy"

            ${lib.concatMapStringsSep "\n" (pkg: ''
              if [ -d "${pkg}/depot" ]; then
                cp -r --no-preserve=mode "${pkg}/depot/." "$out/depot/"
              fi
            '') goaPackages}

            cp "${manifestFile}" "$out/manifest.json"
          '';
    in
    {
      inherit
        target
        image
        toplevel
        deployHid
        sculptSpec
        activeNames
        ;
      extraPresets = renderedExtraPresets;
      # Compatibility shape so `sculpt-rebuild` works identically on targets and configurations
      config.system.build = {
        inherit image toplevel;
      };
    };
in
{
  inherit
    infuse
    loadServicesDir
    resolveServiceGraph
    mkTarget
    ;
}
