# Self-hosted Sculpt OS system closure expression evaluated and built NATIVELY
# by upstream Nix 2.35 running on Sculpt OS (x86_64-genode, zero Linux kernel).
#
# Uses real upstream nixpkgs/lib, amjoseph/infuse.nix, nix/hid.nix, and all
# SixOS services in svcs/by-name/ to produce and schema-validate a real Sculpt OS
# system closure in /nix/store using /bin/bash + /bin/coreutils + /bin/tclsh + /bin/hid.
{
  srcDir ? /src/nix-sculpt,
}:

let
  lib = import (srcDir + "/nixpkgs-lib");
  infuse = (import (srcDir + "/infuse") { inherit lib; }).v1.infuse;
  hid = import (srcDir + "/nix/hid.nix") { inherit lib; };

  # Load real SixOS svcs/by-name/* via lib.makeScope lib.callPackageWith
  svcsDir = srcDir + "/svcs/by-name";
  entries = builtins.readDir svcsDir;
  svcNames = lib.filter (
    name: entries.${name} == "directory" && builtins.pathExists (svcsDir + "/${name}/service.nix")
  ) (builtins.attrNames entries);

  # Lightweight package metadata refs for our native Sculpt depot packages
  extraScope = {
    helloGoa = {
      pname = "hello-goa";
      pkgRef = "nixsculpt/pkg/hello_goa/0.1.0";
    };
    sculptTelegram = {
      pname = "sculpt-telegram";
      pkgRef = "nixsculpt/pkg/sculpt_telegram/0.1.0";
    };
    nixGenode = {
      pname = "nix-genode";
      pkgRef = "nixsculpt/pkg/nix/2.35.6";
    };
  };

  baseSvcs = lib.makeScope lib.callPackageWith (
    self:
    {
      inherit lib infuse hid;
      pkgs = { };
      goaLib = { };
    }
    // extraScope
    // lib.genAttrs svcNames (name: self.callPackage (svcsDir + "/${name}/service.nix") { })
  );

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
              svc = svcs.${cur};
              deps = svc.dependsOn or [ ];
            in
            step (visited ++ [ cur ]) (deps ++ rest);
    in
    step [ ] roots;

  baseTarget = {
    hostName = "sculpt-selfhosted";
    arch = "x86_64";
    board = "pc";
    kernel = "hw";
    gpu = "intel";
    sculptVersion = "26.10";
    enabledServices = [
      "wm-backdrop"
      "system-shell"
      "cpu-load"
      "audio"
      "system-clock"
      "acpi-support"
      "black-hole"
      "hello-goa"
      "sculpt-telegram"
      "nix"
    ];
    svcs = lib.genAttrs svcNames (n: baseSvcs.${n});
  };

  # Exercise real amjoseph/infuse.nix deep capability & input overrides natively on Sculpt OS
  target = infuse baseTarget [
    {
      hostName.__assign = "sculpt-selfhosted-desktop";
      svcs = {
        wm-backdrop.__input = {
          fillColor.__assign = "#182838";
          wallpaperAlpha.__assign = 215;
        };
        nix.child.ram.__assign = "768M";
        sculpt-telegram.child.connect.nic.child.__assign = "network";
      };
    }
  ];

  activeNames = resolveServiceGraph target.svcs target.enabledServices;
  activeSvcs = map (n: target.svcs.${n}) activeNames;
  deployOptions = lib.unique (lib.concatMap (s: s.options or [ ]) activeSvcs);
  packages = lib.unique (lib.concatMap (s: s.goaPackages or [ ]) activeSvcs);

  deployOptionNodes = [
    {
      tag = "option";
      name = "board";
      attrs = {
        required = true;
      };
    }
    {
      tag = "option";
      name = "sculpt";
      attrs = {
        required = true;
      };
    }
    {
      tag = "option";
      name = "managed";
      attrs = {
        required = true;
      };
    }
  ]
  ++ map (opt: {
    tag = "option";
    name = opt;
  }) deployOptions;

  deployChildNodes = lib.concatMap (
    s:
    if (s.child or null) == null then
      [ ]
    else
      let
        c = s.child;
        baseAttrs =
          lib.optionalAttrs ((c.pkg or null) != null) { pkg = c.pkg; }
          // lib.optionalAttrs ((c.binary or null) != null) { binary = c.binary; }
          // lib.optionalAttrs ((c.version or null) != null) { version = c.version; }
          // lib.optionalAttrs ((c.priority or null) != null) { priority = c.priority; }
          // lib.optionalAttrs ((c.ram or null) != null) { ram = c.ram; }
          // lib.optionalAttrs ((c.caps or null) != null) { caps = c.caps; }
          // (c.extraAttrs or { });
        structuredChildren =
          hid.mkConnectNode (c.connect or { })
          ++ hid.mkProvidesNode (c.provides or [ ])
          ++ (c.children or [ ]);
      in
      [
        {
          tag = "child";
          name = c.name or s.name;
          attrs = baseAttrs;
          children = structuredChildren;
          raw = c.rawBody or null;
        }
      ]
  ) activeSvcs;

  deployHid = hid.toHID {
    root = "deploy";
    attrs = {
      info = "Self-hosted Sculpt OS system closure built natively on ${builtins.currentSystem}";
    };
    children = deployOptionNodes ++ deployChildNodes;
  };

  sculptSpec = ''
    # Built natively by Nix on ${builtins.currentSystem}
    platform: ${target.board}
    system:   ${target.board}
    gpu:      ${target.gpu}
    import:   pkg/sculpt_drivers-pc
    depot:    genodelabs
    presets:  empty window_manager nano3d desktop_apps
  '';

  manifestJson = builtins.toJSON {
    inherit (target)
      hostName
      arch
      board
      kernel
      gpu
      sculptVersion
      ;
    builtOn = builtins.currentSystem;
    style = "sixos-infuse-selfhosted";
    activeServices = activeNames;
    deployOptions = deployOptions;
    packages = map (p: p.pkgRef) packages;
  };

  deployFile = builtins.toFile "deploy" deployHid;
  specFile = builtins.toFile "sculpt.spec" sculptSpec;
  manifestFile = builtins.toFile "manifest.json" manifestJson;
  schemaFile = srcDir + "/deploy.hsd";

  builderScript = builtins.toFile "build-sculpt-closure.sh" ''
    export PATH=/bin
    /bin/mkdir -p "$out/config/${target.sculptVersion}"
    /bin/cp "$deployFile" "$out/config/${target.sculptVersion}/deploy"
    /bin/cp "$specFile" "$out/sculpt.spec"
    /bin/cp "$manifestFile" "$out/manifest.json"
    /bin/tclsh /bin/hid check --schema "$schemaFile" "$out/config/${target.sculptVersion}/deploy"
  '';
in
builtins.derivation {
  name = "sculpt-system-closure-${target.hostName}-${target.sculptVersion}";
  system = builtins.currentSystem;
  builder = "/bin/bash";
  args = [ builderScript ];
  inherit
    deployFile
    specFile
    manifestFile
    schemaFile
    ;
}
