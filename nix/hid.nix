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
in
{
  inherit
    renderScalar
    renderAttrs
    renderNode
    toHID
    ;
}
