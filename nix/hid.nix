# Pure Nix -> Sculpt OS 26.10 HID (Human-Inclined Data) DSL & Schema Checker
#
# Allows declaring Sculpt `deploy`, `runtime`, `config`, and `wifi_config` trees
# as first-class Nix attribute sets so `infuse.nix` and NixOS modules can override
# individual routes, quotas, and VFS mounts cleanly without string munging.
{ lib }:

let
  # Render a Nix value into a Sculpt 26.10 HID scalar
  renderScalar =
    v:
    if builtins.isBool v then
      (if v then "yes" else "no")
    else if builtins.isInt v || builtins.isFloat v then
      toString v
    else
      toString v;

  # Render an attribute set of key-value pairs as `| k: v | k2: v2`
  renderAttrs =
    attrs:
    let
      keys = builtins.attrNames attrs;
      pairs = map (k: "${k}: ${renderScalar attrs.${k}}") keys;
    in
    if pairs == [ ] then "" else " | " + lib.concatStringsSep " | " pairs;

  # Render a HID node tree recursively:
  #   { tag = "child"; name = "wm_backdrop"; attrs = { pkg = "..."; }; children = [ ... ]; }
  renderNode =
    indent: node:
    let
      pad = lib.concatStrings (builtins.genList (_: "  ") indent);
      header =
        "${pad}+ ${node.tag}"
        + (if (node.name or null) != null then " ${node.name}" else "")
        + renderAttrs (node.attrs or { });
      childLines = map (renderNode (indent + 1)) (node.children or [ ]);
      rawLines =
        if (node.raw or null) != null then
          map (l: "${pad}  ${l}") (lib.splitString "\n" (lib.removeSuffix "\n" node.raw))
        else
          [ ];
    in
    lib.concatStringsSep "\n" ([ header ] ++ childLines ++ rawLines);

  # Render a complete top-level HID document:
  #   toHID { root = "deploy"; attrs = { info = "..."; }; children = [ ... ]; }
  toHID =
    {
      root,
      attrs ? { },
      children ? [ ],
      raw ? null,
    }:
    let
      headLine = "${root}${renderAttrs attrs}";
      body = map (renderNode 0) children;
      rawPart = if raw != null then [ (lib.removeSuffix "\n" raw) ] else [ ];
    in
    lib.concatStringsSep "\n" ([ headLine ] ++ body ++ rawPart ++ [ "-" ]) + "\n";

  # Convert a structured `connect` attrset into a HID `+ connect` node.
  # Each key is either `"gui"` or `"rom mesa_gpu.lib.so"` / `"fs vm"` / `"report clipboard"`.
  # Each value is one of:
  #   - `"parent"`                                 -> `+ parent`
  #   - `{ parent = true; label = "..."; }`        -> `+ parent | label: ...`
  #   - `{ child = "wm"; }`                        -> `+ child wm`
  #   - `{ child = "gui"; label = "backdrop"; }`   -> `+ child gui | label: backdrop`
  #   - `null`                                     -> omitted (useful for infuse.nix removal!)
  mkConnectNode =
    connectAttrs:
    let
      entries = lib.filterAttrs (_: v: v != null) connectAttrs;
      toRouteNode =
        capKey: target:
        let
          parts = lib.splitString " " capKey;
          tag = builtins.head parts;
          rest = builtins.tail parts;
          capName = if rest == [ ] then null else lib.concatStringsSep " " rest;
          targetNode =
            if target == "parent" then
              { tag = "parent"; }
            else if builtins.isString target then
              {
                tag = "child";
                name = target;
              }
            else if (target.parent or false) then
              {
                tag = "parent";
                attrs = lib.optionalAttrs ((target.label or null) != null) { inherit (target) label; };
              }
            else
              {
                tag = "child";
                name = target.child;
                attrs = lib.optionalAttrs ((target.label or null) != null) { inherit (target) label; };
              };
        in
        {
          inherit tag;
          name = capName;
          children = [ targetNode ];
        };
    in
    if entries == { } then
      [ ]
    else
      [
        {
          tag = "connect";
          children = lib.mapAttrsToList toRouteNode entries;
        }
      ];

  # Convert a structured `provides` list (e.g. `[ "gpu" "rom mesa_gpu.lib.so" ]`) into `+ provides`.
  mkProvidesNode =
    providesList:
    if providesList == [ ] then
      [ ]
    else
      [
        {
          tag = "provides";
          children = map (
            entry:
            let
              parts = lib.splitString " " entry;
            in
            {
              tag = builtins.head parts;
              name = if builtins.length parts > 1 then lib.concatStringsSep " " (builtins.tail parts) else null;
            }
          ) providesList;
        }
      ];

  # Convert a structured child spec `{ name, pkg?, binary?, ... }` into a HID `+ child` node.
  mkChildNode =
    c:
    let
      baseAttrs =
        lib.optionalAttrs ((c.pkg or null) != null) { pkg = c.pkg; }
        // lib.optionalAttrs ((c.binary or null) != null) { binary = c.binary; }
        // lib.optionalAttrs ((c.version or null) != null) { version = c.version; }
        // lib.optionalAttrs ((c.priority or null) != null) { priority = c.priority; }
        // lib.optionalAttrs ((c.ram or null) != null) { ram = c.ram; }
        // lib.optionalAttrs ((c.caps or null) != null) { caps = c.caps; }
        // (c.extraAttrs or { });
    in
    {
      tag = "child";
      inherit (c) name;
      attrs = baseAttrs;
      children =
        mkConnectNode (c.connect or { }) ++ mkProvidesNode (c.provides or [ ]) ++ (c.children or [ ]);
      raw = c.rawBody or null;
    };

  # Render a complete Sculpt 26.10 `deploy` HID document from structured Nix options & children.
  # `children` may be either an attrset `{ <name> = { pkg = ...; ... }; }` or a list of `{ name = ...; ... }`.
  mkDeployHID =
    {
      info ? null,
      options ? [ ],
      children ? [ ],
      includeBaseOptions ? true,
    }:
    let
      baseOptionNodes = lib.optionals includeBaseOptions [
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
      ];
      extraOptionNodes = map (opt: {
        tag = "option";
        name = opt;
      }) (lib.unique options);
      childList =
        if builtins.isAttrs children then
          lib.mapAttrsToList (name: c: c // { inherit name; }) children
        else
          children;
    in
    toHID {
      root = "deploy";
      attrs = lib.optionalAttrs (info != null) { inherit info; };
      children = baseOptionNodes ++ extraOptionNodes ++ map mkChildNode childList;
    };

  # Render a Sculpt `pkg` `runtime` HID document from structured Nix attributes.
  mkRuntimeHID =
    {
      ram,
      caps,
      binary,
      config ? null,
      requires ? [ ],
      content ? [ ],
    }:
    let
      toReqNode =
        r:
        if builtins.isString r then
          { tag = r; }
        else
          {
            tag = r.service;
            attrs = lib.optionalAttrs ((r.label or null) != null) { inherit (r) label; };
          };
      toRomNode =
        c:
        if builtins.isString c then
          {
            tag = "rom";
            attrs = {
              label = c;
            };
          }
        else
          {
            tag = "rom";
            attrs = {
              label = c.label;
            }
            // lib.optionalAttrs ((c.as or null) != null) { inherit (c) as; };
          };
    in
    toHID {
      root = "runtime";
      attrs = {
        inherit ram caps binary;
      }
      // lib.optionalAttrs (config != null) { inherit config; };
      children =
        lib.optional (requires != [ ]) {
          tag = "requires";
          children = map toReqNode requires;
        }
        ++ lib.optional (content != [ ]) {
          tag = "content";
          children = map toRomNode content;
        };
    };

  # Pure Nix derivation check that validates a HID file against a Genode `.hsd` schema
  # (or checks syntax via `tool/hid format` when `schema` is null).
  checkHID =
    {
      pkgs,
      genodeSrc,
      name,
      hidText,
      schema ? null,
    }:
    let
      hidFile = pkgs.writeText "${name}.hid" hidText;
    in
    pkgs.runCommand "hid-check-${name}"
      {
        nativeBuildInputs = [ pkgs.tcl ];
        LANG = "C.UTF-8";
        LC_ALL = "C.UTF-8";
      }
      ''
        ${
          if schema != null then
            ''
              tclsh "${genodeSrc}/tool/hid" check \
                --schema "${genodeSrc}/${schema}" \
                "${hidFile}"
            ''
          else
            ''
              tclsh "${genodeSrc}/tool/hid" format "${hidFile}" > /dev/null
            ''
        }
        cp "${hidFile}" "$out"
      '';
in
{
  inherit
    renderScalar
    renderAttrs
    renderNode
    toHID
    mkConnectNode
    mkProvidesNode
    mkChildNode
    mkDeployHID
    mkRuntimeHID
    checkHID
    ;
}
